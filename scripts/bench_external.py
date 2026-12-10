#!/usr/bin/env python3
"""Reproducible external benchmark suite for XinOrigin/moon_cel.

Compares `moon-cel` (Native Release, 0-import WasmGC, 0-import Wasm 1.0, JS) against:
  1. Google official `cel.dev/cel-go` (Native Go arm64/amd64 AND `GOOS=js GOARCH=wasm`)
  2. `@marcbachmann/cel-js` (pure JS CEL engine in Node.js)
  3. Native V8 `RegExp` on ReDoS catastrophic backtracking (`^(a+)+b$`)

All Go and npm temporary workspaces are created under `/tmp/moon_cel_ext_bench` (or
`--tmp-dir`) and cleaned up automatically on exit unless `--keep-tmp` is passed.

Usage:
    python3 scripts/bench_external.py --write-svg
    python3 scripts/bench_external.py --no-moon-build --write-svg --output-json /tmp/out.json
"""

from __future__ import annotations

import argparse
import gzip
import json
import math
import os
from pathlib import Path
import platform
try:
    import pwd
except ImportError:
    pwd = None
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from typing import Any
from xml.sax.saxutils import escape as xml_escape

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TMP_DIR = Path("/tmp/moon_cel_ext_bench")
SVG_OUT_PATH = REPO_ROOT / "docs" / "assets" / "bench_external.svg"

GO_NATIVE_SRC = r'''//go:build !wasm

package main

import (
	"encoding/json"
	"fmt"
	"math"
	"regexp"
	"sort"
	"strings"
	"time"

	"cel.dev/cel-go/cel"
	"cel.dev/cel-go/ext"
)

type BenchResult struct {
	Name     string  `json:"name"`
	MeanUs   float64 `json:"mean_us"`
	MedianUs float64 `json:"median_us"`
	MinUs    float64 `json:"min_us"`
	MaxUs    float64 `json:"max_us"`
	Iters    int     `json:"iters"`
	Check    string  `json:"check"`
}

func runBench(name string, warmup int, rounds int, batch int, fn func() string) BenchResult {
	var check string
	for i := 0; i < warmup; i++ {
		check = fn()
	}
	samples := make([]float64, rounds)
	for r := 0; r < rounds; r++ {
		t0 := time.Now()
		for i := 0; i < batch; i++ {
			check = fn()
		}
		dt := time.Since(t0)
		samples[r] = float64(dt.Nanoseconds()) / 1000.0 / float64(batch)
	}
	sort.Float64s(samples)
	sum := 0.0
	for _, s := range samples {
		sum += s
	}
	mean := sum / float64(len(samples))
	median := samples[len(samples)/2]
	if len(samples)%2 == 0 {
		median = (samples[len(samples)/2-1] + samples[len(samples)/2]) / 2.0
	}
	return BenchResult{
		Name:     name,
		MeanUs:   math.Round(mean*1000) / 1000,
		MedianUs: math.Round(median*1000) / 1000,
		MinUs:    math.Round(samples[0]*1000) / 1000,
		MaxUs:    math.Round(samples[len(samples)-1]*1000) / 1000,
		Iters:    rounds * batch,
		Check:    check,
	}
}

func mustNewEnv(opts ...cel.EnvOption) *cel.Env {
	base := []cel.EnvOption{
		cel.OptionalTypes(),
		ext.Bindings(),
		ext.Strings(),
		ext.Math(),
		ext.Encoders(),
		ext.Lists(),
		ext.Sets(),
		ext.TwoVarComprehensions(),
	}
	base = append(base, opts...)
	env, err := cel.NewEnv(base...)
	if err != nil {
		panic(err)
	}
	return env
}

func main() {
	guardrailEnv := mustNewEnv(
		cel.Variable("tool", cel.MapType(cel.StringType, cel.DynType)),
		cel.Variable("agent", cel.MapType(cel.StringType, cel.DynType)),
	)
	k8sEnv := mustNewEnv(
		cel.Variable("pod", cel.MapType(cel.StringType, cel.DynType)),
	)
	scaleEnv := mustNewEnv(
		cel.Variable("paths", cel.ListType(cel.StringType)),
	)
	partialEnv := mustNewEnv(
		cel.Variable("request", cel.MapType(cel.StringType, cel.DynType)),
		cel.Variable("user", cel.MapType(cel.StringType, cel.DynType)),
		cel.Variable("device", cel.MapType(cel.StringType, cel.DynType)),
	)
	strEnv := mustNewEnv(
		cel.Variable("s", cel.StringType),
	)
	listEnv := mustNewEnv(
		cel.Variable("xs", cel.ListType(cel.IntType)),
	)

	compileExpr := `agent.env == 'prod' && (1 + 2 * 3 == 7) && tool.paths.all(p, !p.matches(r'(?i)(\.env|secret|id_rsa)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)`
	guardrailExpr := `tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\s+-rf|curl.*\|\s*sh)') && timestamp(agent.timestamp).getHours() >= 8 && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)`
	guardrailJSON := `{"tool":{"name":"git_diff","category":"vcs","command":"git diff HEAD~1","target_host":"api.github.com","estimated_cost_usd":0.15,"paths":["src/main.mbt"]},"agent":{"agent_id":"agt-7","env":"prod","trust_tier":3,"human_approved":false,"allowed_tools":["read_file","git_diff","run_tests"],"timestamp":"2026-12-07T14:30:00Z"}}`
	k8sExpr := `pod.containers.all(c, !c.?privileged.orValue(false) && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')`
	k8sJSON := `{"pod":{"containers":[{"name":"api","privileged":false,"image":"gcr.io/corp/api:v2","cpu_millis":1000},{"name":"worker","privileged":false,"image":"gcr.io/corp/worker:v2","cpu_millis":1500},{"name":"sidecar","privileged":false,"image":"gcr.io/corp/envoy:v1","cpu_millis":250}],"volumes":[{"name":"cfg","type":"configMap"},{"name":"tmp","type":"emptyDir"}]}}`
	scaleExpr := `paths.all(p, !p.matches(r'(?i)(\.env|id_rsa|secret)'))`
	partialExpr := `request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))`
	partialJSON := `{"request":{"env":"prod"},"user":{"role":"sre","clearance":4},"device":{}}`
	redosVarExpr := `!s.matches('^(a+)+b$')`
	kleeneVarExpr := `xs.exists(x, 10 / x == 10)`

	var guardrailMap map[string]any
	if err := json.Unmarshal([]byte(guardrailJSON), &guardrailMap); err != nil {
		panic(err)
	}
	var k8sMap map[string]any
	if err := json.Unmarshal([]byte(k8sJSON), &k8sMap); err != nil {
		panic(err)
	}
	var partialMap map[string]any
	if err := json.Unmarshal([]byte(partialJSON), &partialMap); err != nil {
		panic(err)
	}

	paths := make([]string, 200)
	for i := 0; i < 200; i++ {
		paths[i] = fmt.Sprintf("src/pkg/file_%d.mbt", i)
	}
	scaleMap := map[string]any{"paths": paths}
	kleeneMap := map[string]any{"xs": []int64{0, 1, 2, 3}}

	mustProg := func(env *cel.Env, expr string, opts ...cel.ProgramOption) (*cel.Ast, cel.Program) {
		ast, iss := env.Compile(expr)
		if iss != nil && iss.Err() != nil {
			panic(fmt.Errorf("compile %s: %w", expr, iss.Err()))
		}
		prg, err := env.Program(ast, opts...)
		if err != nil {
			panic(err)
		}
		return ast, prg
	}

	_, guardrailPrg := mustProg(guardrailEnv, guardrailExpr, cel.EvalOptions(cel.OptOptimize))
	_, k8sPrg := mustProg(k8sEnv, k8sExpr, cel.EvalOptions(cel.OptOptimize))
	_, scalePrg := mustProg(scaleEnv, scaleExpr, cel.EvalOptions(cel.OptOptimize))
	partialAst, partialPrg := mustProg(partialEnv, partialExpr, cel.EvalOptions(cel.OptTrackState, cel.OptPartialEval))
	_, redosVarPrg := mustProg(strEnv, redosVarExpr, cel.EvalOptions(cel.OptOptimize))
	_, kleenePrg := mustProg(listEnv, kleeneVarExpr, cel.EvalOptions(cel.OptOptimize))

	partialVars, err := cel.PartialVars(
		partialMap,
		cel.AttributePattern("device").QualString("trusted"),
		cel.AttributePattern("user").QualString("mfa_verified"),
	)
	if err != nil {
		panic(err)
	}

	re30 := regexp.MustCompile(`^(a+)+b$`)
	evil24 := strings.Repeat("a", 24) + "!"
	evil28 := strings.Repeat("a", 28) + "!"
	evil30 := strings.Repeat("a", 30) + "!"
	redos24Map := map[string]any{"s": evil24}
	redos28Map := map[string]any{"s": evil28}

	results := []BenchResult{
		runBench("compile_full", 50, 11, 200, func() string {
			ast, iss := guardrailEnv.Compile(compileExpr)
			if iss != nil && iss.Err() != nil {
				panic(iss.Err())
			}
			prg, err := guardrailEnv.Program(ast, cel.EvalOptions(cel.OptOptimize))
			if err != nil || prg == nil {
				panic(err)
			}
			return "ok"
		}),
		runBench("compile_ast_only", 50, 11, 200, func() string {
			ast, iss := guardrailEnv.Compile(compileExpr)
			if iss != nil && iss.Err() != nil || ast == nil {
				panic(iss.Err())
			}
			return "ok"
		}),
		runBench("eval_guardrail_preparsed", 200, 11, 5000, func() string {
			out, _, err := guardrailPrg.Eval(guardrailMap)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_guardrail_json", 200, 11, 2000, func() string {
			var m map[string]any
			if err := json.Unmarshal([]byte(guardrailJSON), &m); err != nil {
				panic(err)
			}
			out, _, err := guardrailPrg.Eval(m)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_k8s_comprehension", 200, 11, 3000, func() string {
			out, _, err := k8sPrg.Eval(k8sMap)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_scale_n200_regex", 20, 11, 200, func() string {
			out, _, err := scalePrg.Eval(scaleMap)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_partial_residual_ast", 100, 11, 1000, func() string {
			_, details, err := partialPrg.Eval(partialVars)
			if err != nil {
				panic(err)
			}
			resAst, err := partialEnv.ResidualAst(partialAst, details)
			if err != nil || resAst == nil {
				panic(err)
			}
			return "residual_ast"
		}),
		runBench("eval_partial_residual_pretty", 100, 11, 1000, func() string {
			_, details, err := partialPrg.Eval(partialVars)
			if err != nil {
				panic(err)
			}
			resAst, err := partialEnv.ResidualAst(partialAst, details)
			if err != nil {
				panic(err)
			}
			s, err := cel.AstToString(resAst)
			if err != nil {
				panic(err)
			}
			return s
		}),
		runBench("regex_direct_redos_30a", 200, 11, 10000, func() string {
			return fmt.Sprintf("%v", re30.MatchString(evil30))
		}),
		runBench("eval_cel_redos_24a", 200, 11, 5000, func() string {
			out, _, err := redosVarPrg.Eval(redos24Map)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_cel_redos_28a", 200, 11, 5000, func() string {
			out, _, err := redosVarPrg.Eval(redos28Map)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		runBench("eval_kleene_absorption", 200, 11, 5000, func() string {
			out, _, err := kleenePrg.Eval(kleeneMap)
			if err != nil {
				panic(err)
			}
			return fmt.Sprintf("%v", out.Value())
		}),
	}
	b, _ := json.MarshalIndent(results, "", "  ")
	fmt.Println(string(b))
}
'''

GO_WASM_SRC = r'''//go:build js && wasm

package main

import (
	"encoding/json"
	"fmt"
	"sync"
	"syscall/js"

	"cel.dev/cel-go/cel"
	"cel.dev/cel-go/ext"
)

func mustNewEnv(opts ...cel.EnvOption) *cel.Env {
	base := []cel.EnvOption{
		cel.OptionalTypes(),
		ext.Bindings(),
		ext.Strings(),
		ext.Math(),
		ext.Encoders(),
		ext.Lists(),
		ext.Sets(),
		ext.TwoVarComprehensions(),
	}
	base = append(base, opts...)
	env, err := cel.NewEnv(base...)
	if err != nil {
		panic(err)
	}
	return env
}

func main() {
	compileExpr := `agent.env == 'prod' && (1 + 2 * 3 == 7) && tool.paths.all(p, !p.matches(r'(?i)(\.env|secret|id_rsa)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)`
	guardrailExpr := `tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\s+-rf|curl.*\|\s*sh)') && cel.bind(h, timestamp(agent.timestamp).getHours(), h >= 8 && h < 20) && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)`
	k8sExpr := `pod.containers.all(c, !c.?privileged.orValue(false) && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')`
	partialExpr := `request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))`
	// Variables s & b prevent OptOptimize from constant-folding W4 away at compile time.
	w4Expr := `!s.matches('^(a+)+b$') && string(base64.decode(base64.encode(b))).upperAscii().split('-').join('_') == 'MOON_CEL_WASM' && math.greatest(10, 42, 7) == 42`
	redosVarExpr := `!s.matches('^(a+)+b$')`

	mustProg := func(env *cel.Env, expr string, opts ...cel.ProgramOption) (*cel.Ast, cel.Program) {
		ast, iss := env.Compile(expr)
		if iss != nil && iss.Err() != nil {
			panic(iss.Err())
		}
		prg, err := env.Program(ast, opts...)
		if err != nil {
			panic(err)
		}
		return ast, prg
	}

	var (
		guardrailEnvOnce sync.Once
		guardrailEnv     *cel.Env

		guardrailOnce sync.Once
		guardrailPrg  cel.Program
		guardrailMap  map[string]any

		k8sOnce sync.Once
		k8sPrg  cel.Program
		k8sMap  map[string]any

		partialOnce sync.Once
		partialEnv  *cel.Env
		partialAst  *cel.Ast
		partialPrg  cel.Program
		partialVars cel.PartialActivation

		w4Once sync.Once
		w4Prg  cel.Program
		w4Map  map[string]any

		redosVarOnce sync.Once
		redosVarPrg  cel.Program
	)

	ensureGuardrailEnv := func() {
		guardrailEnvOnce.Do(func() {
			guardrailEnv = mustNewEnv(
				cel.Variable("tool", cel.MapType(cel.StringType, cel.DynType)),
				cel.Variable("agent", cel.MapType(cel.StringType, cel.DynType)),
			)
		})
	}
	ensureGuardrail := func() {
		guardrailOnce.Do(func() {
			ensureGuardrailEnv()
			_, guardrailPrg = mustProg(guardrailEnv, guardrailExpr, cel.EvalOptions(cel.OptOptimize))
			if err := json.Unmarshal([]byte(`{"tool":{"name":"git_diff","category":"vcs","command":"git diff HEAD~1","target_host":"api.github.com","estimated_cost_usd":0.15,"paths":["src/main.mbt"]},"agent":{"agent_id":"agt-7","env":"prod","trust_tier":3,"human_approved":false,"allowed_tools":["read_file","git_diff","run_tests"],"timestamp":"2026-12-07T14:30:00Z"}}`), &guardrailMap); err != nil {
				panic(err)
			}
		})
	}
	ensureK8s := func() {
		k8sOnce.Do(func() {
			k8sEnv := mustNewEnv(
				cel.Variable("pod", cel.MapType(cel.StringType, cel.DynType)),
			)
			_, k8sPrg = mustProg(k8sEnv, k8sExpr, cel.EvalOptions(cel.OptOptimize))
			if err := json.Unmarshal([]byte(`{"pod":{"containers":[{"name":"api","privileged":false,"image":"gcr.io/corp/api:v2","cpu_millis":1000},{"name":"worker","privileged":false,"image":"gcr.io/corp/worker:v2","cpu_millis":1500},{"name":"sidecar","privileged":false,"image":"gcr.io/corp/envoy:v1","cpu_millis":250}],"volumes":[{"name":"cfg","type":"configMap"},{"name":"tmp","type":"emptyDir"}]}}`), &k8sMap); err != nil {
				panic(err)
			}
		})
	}
	ensurePartial := func() {
		partialOnce.Do(func() {
			partialEnv = mustNewEnv(
				cel.Variable("request", cel.MapType(cel.StringType, cel.DynType)),
				cel.Variable("user", cel.MapType(cel.StringType, cel.DynType)),
				cel.Variable("device", cel.MapType(cel.StringType, cel.DynType)),
			)
			partialAst, partialPrg = mustProg(partialEnv, partialExpr, cel.EvalOptions(cel.OptTrackState, cel.OptPartialEval))
			var partialMap map[string]any
			if err := json.Unmarshal([]byte(`{"request":{"env":"prod"},"user":{"role":"sre","clearance":4},"device":{}}`), &partialMap); err != nil {
				panic(err)
			}
			var err error
			partialVars, err = cel.PartialVars(
				partialMap,
				cel.AttributePattern("device").QualString("trusted"),
				cel.AttributePattern("user").QualString("mfa_verified"),
			)
			if err != nil {
				panic(err)
			}
		})
	}
	ensureW4 := func() {
		w4Once.Do(func() {
			w4Env := mustNewEnv(
				cel.Variable("s", cel.StringType),
				cel.Variable("b", cel.BytesType),
			)
			_, w4Prg = mustProg(w4Env, w4Expr, cel.EvalOptions(cel.OptOptimize))
			w4Map = map[string]any{
				"s": "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!",
				"b": []byte("moon-cel-wasm"),
			}
		})
	}
	ensureRedosVar := func() {
		redosVarOnce.Do(func() {
			strEnv := mustNewEnv(
				cel.Variable("s", cel.StringType),
			)
			_, redosVarPrg = mustProg(strEnv, redosVarExpr, cel.EvalOptions(cel.OptOptimize))
		})
	}

	api := map[string]any{
		"compile": js.FuncOf(func(this js.Value, args []js.Value) any {
			ensureGuardrailEnv()
			src := compileExpr
			if len(args) > 0 {
				src = args[0].String()
			}
			ast, iss := guardrailEnv.Compile(src)
			if iss != nil && iss.Err() != nil {
				return "ERR:" + iss.Err().Error()
			}
			_, err := guardrailEnv.Program(ast, cel.EvalOptions(cel.OptOptimize))
			if err != nil {
				return "ERR:" + err.Error()
			}
			return "OK"
		}),
		"evalGuardrailJSON": js.FuncOf(func(this js.Value, args []js.Value) any {
			ensureGuardrail()
			var m map[string]any
			if err := json.Unmarshal([]byte(args[0].String()), &m); err != nil {
				return "ERR:" + err.Error()
			}
			out, _, err := guardrailPrg.Eval(m)
			if err != nil {
				return "ERR:" + err.Error()
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		"evalK8sJSON": js.FuncOf(func(this js.Value, args []js.Value) any {
			ensureK8s()
			var m map[string]any
			if err := json.Unmarshal([]byte(args[0].String()), &m); err != nil {
				return "ERR:" + err.Error()
			}
			out, _, err := k8sPrg.Eval(m)
			if err != nil {
				return "ERR:" + err.Error()
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		"evalPartialJSON": js.FuncOf(func(this js.Value, args []js.Value) any {
			ensurePartial()
			var m map[string]any
			if err := json.Unmarshal([]byte(args[0].String()), &m); err != nil {
				return "ERR:" + err.Error()
			}
			pv, err := cel.PartialVars(
				m,
				cel.AttributePattern("device").QualString("trusted"),
				cel.AttributePattern("user").QualString("mfa_verified"),
			)
			if err != nil {
				return "ERR:" + err.Error()
			}
			_, details, err := partialPrg.Eval(pv)
			if err != nil {
				return "ERR:" + err.Error()
			}
			resAst, err := partialEnv.ResidualAst(partialAst, details)
			if err != nil {
				return "ERR:" + err.Error()
			}
			s, err := cel.AstToString(resAst)
			if err != nil {
				return "ERR:" + err.Error()
			}
			return s
		}),
		"evalRedosVar": js.FuncOf(func(this js.Value, args []js.Value) any {
			ensureRedosVar()
			out, _, err := redosVarPrg.Eval(map[string]any{"s": args[0].String()})
			if err != nil {
				return "ERR:" + err.Error()
			}
			return fmt.Sprintf("%v", out.Value())
		}),
		"arenaRun": js.FuncOf(func(this js.Value, args []js.Value) any {
			id := args[0].Int()
			iters := args[1].Int()
			acc := 0
			switch id {
			case 0:
				ensureGuardrailEnv()
				for i := 0; i < iters; i++ {
					ast, iss := guardrailEnv.Compile(compileExpr)
					if iss == nil || iss.Err() == nil {
						if prg, err := guardrailEnv.Program(ast, cel.EvalOptions(cel.OptOptimize)); err == nil && prg != nil {
							acc++
						}
					}
				}
			case 1:
				ensureGuardrail()
				for i := 0; i < iters; i++ {
					out, _, err := guardrailPrg.Eval(guardrailMap)
					if err == nil && out.Value() == true {
						acc++
					}
				}
			case 2:
				ensureK8s()
				for i := 0; i < iters; i++ {
					out, _, err := k8sPrg.Eval(k8sMap)
					if err == nil && out.Value() == true {
						acc++
					}
				}
			case 3:
				ensurePartial()
				for i := 0; i < iters; i++ {
					_, details, err := partialPrg.Eval(partialVars)
					if err == nil {
						if resAst, err2 := partialEnv.ResidualAst(partialAst, details); err2 == nil {
							if s, err3 := cel.AstToString(resAst); err3 == nil {
								acc += len(s)
							}
						}
					}
				}
			default:
				ensureW4()
				for i := 0; i < iters; i++ {
					out, _, err := w4Prg.Eval(w4Map)
					if err == nil && out.Value() == true {
						acc++
					}
				}
			}
			return acc
		}),
	}
	js.Global().Set("__celGoWasm", js.ValueOf(api))
	select {}
}
'''

NODE_COLD_START_JS = r'''
const fs = require("fs");
const { performance } = require("perf_hooks");

const mode = process.argv[2];
const wasmPath = process.argv[3];
const wasmExecPath = process.argv[4] || "";

(async () => {
  const bytes = fs.readFileSync(wasmPath);
  const t0 = performance.now();
  if (mode === "moon_wasm") {
    const mod = await WebAssembly.compile(bytes);
    const inst = await WebAssembly.instantiate(mod, {});
    const checksum = inst.exports.arena_run(1, 1);
    const ms = performance.now() - t0;
    console.log(JSON.stringify({
      cold_start_ms: +ms.toFixed(3),
      imports: WebAssembly.Module.imports(mod).length,
      exports: WebAssembly.Module.exports(mod).length,
      check: checksum,
    }));
  } else if (mode === "cel_go_wasm") {
    require(wasmExecPath);
    const go = new globalThis.Go();
    const mod = await WebAssembly.compile(bytes);
    const inst = await WebAssembly.instantiate(mod, go.importObject);
    go.run(inst);
    while (!globalThis.__celGoWasm) {
      await new Promise((r) => setImmediate(r));
    }
    const ok = globalThis.__celGoWasm.arenaRun(1, 1);
    if (ok !== 1) {
      throw new Error(`cel-go cold start check failed: expected 1, got ${ok}`);
    }
    const ms = performance.now() - t0;
    console.log(JSON.stringify({
      cold_start_ms: +ms.toFixed(3),
      imports: WebAssembly.Module.imports(mod).length,
      exports: WebAssembly.Module.exports(mod).length,
      import_names: WebAssembly.Module.imports(mod).map((x) => `${x.module}.${x.name}`),
      check: ok,
    }));
  }
  process.exit(0);
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
'''

NODE_BENCH_MJS = r'''
import fs from "node:fs";
import { createRequire } from "node:module";
import { performance } from "node:perf_hooks";
import { pathToFileURL } from "node:url";

const require = createRequire(import.meta.url);
const cfg = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));

const { createCelEngine } = await import(pathToFileURL(cfg.npmIndexPath).href);
const moonJsApi = require(cfg.moonJsPath);

let celJsEnv = null;
let celJsVersion = null;
if (cfg.celJsDir && fs.existsSync(cfg.celJsDir)) {
  try {
    const pkgPath = `${cfg.celJsDir}/node_modules/@marcbachmann/cel-js/package.json`;
    const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
    celJsVersion = pkg.version;
    const modUrl = pathToFileURL(`${cfg.celJsDir}/node_modules/@marcbachmann/cel-js/lib/index.js`).href;
    const celJsMod = await import(modUrl);
    celJsEnv = new celJsMod.Environment({
      enableOptionalTypes: true,
      unlistedVariablesAreDyn: true,
    });
  } catch (e) {
    celJsEnv = null;
  }
}

function stats(samples) {
  const sorted = [...samples].sort((a, b) => a - b);
  const sum = sorted.reduce((acc, v) => acc + v, 0);
  const mean = sum / sorted.length;
  const mid = Math.floor(sorted.length / 2);
  const median = sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
  return {
    mean_us: +mean.toFixed(3),
    median_us: +median.toFixed(3),
    min_us: +sorted[0].toFixed(3),
    max_us: +sorted[sorted.length - 1].toFixed(3),
  };
}

function benchLoop(rounds, batch, warmup, fn) {
  let last;
  for (let i = 0; i < warmup; i++) last = fn();
  const samples = [];
  for (let r = 0; r < rounds; r++) {
    const t0 = performance.now();
    for (let i = 0; i < batch; i++) last = fn();
    const dtUs = ((performance.now() - t0) * 1000) / batch;
    samples.push(dtUs);
  }
  return { ...stats(samples), iters: rounds * batch, check: String(last) };
}

function benchArena(rounds, batch, fn) {
  fn(Math.min(10, Math.max(2, Math.floor(batch / 10))));
  const samples = [];
  let last = 0;
  for (let r = 0; r < rounds; r++) {
    const t0 = performance.now();
    last = fn(batch);
    const dtUs = ((performance.now() - t0) * 1000) / batch;
    samples.push(dtUs);
  }
  return { ...stats(samples), iters: rounds * batch, check: last };
}

// Instantiate moon-cel WasmGC & Wasm 1.0 raw arena exports + npm SDK
const gcBytes = fs.readFileSync(cfg.moonGcPath);
const w1Bytes = fs.readFileSync(cfg.moonW1Path);
const gcMod = await WebAssembly.compile(gcBytes);
const w1Mod = await WebAssembly.compile(w1Bytes);
const gcExp = (await WebAssembly.instantiate(gcMod, {})).exports;
const w1Exp = (await WebAssembly.instantiate(w1Mod, {})).exports;
const moonSdk = await createCelEngine(cfg.moonGcPath);

// Instantiate cel-go Wasm
require(cfg.wasmExecPath);
const go = new globalThis.Go();
const goBytes = fs.readFileSync(cfg.celGoWasmPath);
const goMod = await WebAssembly.compile(goBytes);
const goInst = await WebAssembly.instantiate(goMod, go.importObject);
go.run(goInst);
while (!globalThis.__celGoWasm) {
  await new Promise((r) => setImmediate(r));
}
const celGoWasm = globalThis.__celGoWasm;

// 1. In-Wasm / In-Engine Arena (W0..W4)
const arenaWorkloads = [
  { id: 0, key: "w0_compile", name: "W0: Full Compile Pipeline", batchMoon: 200, batchGo: 25 },
  { id: 1, key: "w1_guardrail", name: "W1: AI Agent MCP Guardrail (cel.bind + Regex + Chrono)", batchMoon: 500, batchGo: 250 },
  { id: 2, key: "w2_k8s", name: "W2: K8s Admission Comprehension + .? Optional (N=3)", batchMoon: 400, batchGo: 250 },
  { id: 3, key: "w3_partial", name: "W3: Partial Eval + Residual AST Pruning", batchMoon: 500, batchGo: 60 },
  { id: 4, key: "w4_redos_ext", name: "W4: ReDoS NFA (28 'a's) + Base64 + Strings + Math", batchMoon: 400, batchGo: 200 },
];

const arenaResults = {};
for (const w of arenaWorkloads) {
  const rGc = benchArena(7, w.batchMoon, (n) => gcExp.arena_run(w.id, n));
  const rW1 = benchArena(7, w.batchMoon, (n) => w1Exp.arena_run(w.id, n));
  const rJs = benchArena(7, w.batchMoon, (n) => moonJsApi.arenaRun(w.id, n));
  if (rGc.check !== rW1.check || rGc.check !== rJs.check) {
    throw new Error(`3-backend parity mismatch on ${w.key}: gc=${rGc.check} w1=${rW1.check} js=${rJs.check}`);
  }
  const rGo = benchArena(7, w.batchGo, (n) => celGoWasm.arenaRun(w.id, n));
  arenaResults[w.key] = {
    name: w.name,
    parity: "BIT_EXACT",
    checksum: rGc.check,
    moon_wasmgc: rGc,
    moon_wasm1: rW1,
    moon_js: rJs,
    cel_go_wasm: rGo,
  };
}

// 2. JS <-> Wasm JSON Boundary Benchmarks (real-world Node/Edge calls)
const guardrailExpr = "tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\\s+-rf|curl.*\\|\\s*sh)') && cel.bind(h, timestamp(agent.timestamp).getHours(), h >= 8 && h < 20) && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)";
const guardrailExprNoFlag = "tool.name in agent.allowed_tools && !tool.command.matches(r'(rm\\s+-rf|curl.*\\|\\s*sh)') && cel.bind(h, timestamp(agent.timestamp).getHours(), h >= 8 && h < 20) && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)";
const guardrailCtx = {
  tool: {
    name: "git_diff",
    category: "vcs",
    command: "git diff HEAD~1",
    target_host: "api.github.com",
    estimated_cost_usd: 0.15,
    paths: ["src/main.mbt"],
  },
  agent: {
    agent_id: "agt-7",
    env: "prod",
    trust_tier: 3,
    human_approved: false,
    allowed_tools: ["read_file", "git_diff", "run_tests"],
    timestamp: "2026-12-07T14:30:00Z",
  },
};
const guardrailJson = JSON.stringify(guardrailCtx);

const k8sExpr = "pod.containers.all(c, !c.?privileged.orValue(false) && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')";
const k8sCtx = {
  pod: {
    containers: [
      { name: "api", privileged: false, image: "gcr.io/corp/api:v2", cpu_millis: 1000 },
      { name: "worker", privileged: false, image: "gcr.io/corp/worker:v2", cpu_millis: 1500 },
      { name: "sidecar", privileged: false, image: "gcr.io/corp/envoy:v1", cpu_millis: 250 },
    ],
    volumes: [
      { name: "cfg", type: "configMap" },
      { name: "tmp", type: "emptyDir" },
    ],
  },
};
const k8sJson = JSON.stringify(k8sCtx);

const partialExpr = "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))";
const partialCtx = { request: { env: "prod" }, user: { role: "sre", clearance: 4 }, device: {} };
const partialJson = JSON.stringify(partialCtx);

const hGuard = moonSdk.compile(guardrailExpr);
const hK8s = moonSdk.compile(k8sExpr);
const hPartial = moonSdk.compile(partialExpr);
const hRedos = moonSdk.compile("!s.matches('^(a+)+b$')");

const ffiResults = {
  guardrail_json: {
    moon_wasmgc_sdk: benchLoop(7, 300, 30, () => hGuard.eval(guardrailCtx).value_json),
    cel_go_wasm_ffi: benchLoop(7, 150, 15, () => celGoWasm.evalGuardrailJSON(guardrailJson)),
  },
  k8s_json: {
    moon_wasmgc_sdk: benchLoop(7, 300, 30, () => hK8s.eval(k8sCtx).value_json),
    cel_go_wasm_ffi: benchLoop(7, 150, 15, () => celGoWasm.evalK8sJSON(k8sJson)),
  },
  partial_json: {
    moon_wasmgc_sdk: benchLoop(7, 300, 30, () => hPartial.evalPartial(partialCtx, ["device.trusted", "user.mfa_verified"]).residual),
    cel_go_wasm_ffi: benchLoop(7, 50, 5, () => celGoWasm.evalPartialJSON(partialJson)),
  },
  redos_28a_var: {
    moon_wasmgc_sdk: benchLoop(7, 400, 30, () => hRedos.eval({ s: "a".repeat(28) + "!" }).value_json),
    cel_go_wasm_ffi: benchLoop(7, 200, 15, () => celGoWasm.evalRedosVar("a".repeat(28) + "!")),
  },
};

// Optional @marcbachmann/cel-js benchmarks (pure JS objects, no JSON serialization)
let celJsResults = null;
if (celJsEnv) {
  let supportsRe2InlineFlags = true;
  let re2FlagError = "";
  try {
    celJsEnv.parse(guardrailExpr)(guardrailCtx);
  } catch (e) {
    supportsRe2InlineFlags = false;
    re2FlagError = e.message.split("\n")[0];
  }
  const pGuardNoFlag = celJsEnv.parse(guardrailExprNoFlag);
  const pK8s = celJsEnv.parse(k8sExpr);
  celJsResults = {
    version: celJsVersion,
    supports_re2_inline_flags: supportsRe2InlineFlags,
    re2_flag_error: re2FlagError,
    compile_no_flag: benchLoop(7, 500, 50, () => Boolean(celJsEnv.parse(guardrailExprNoFlag))),
    eval_guardrail_no_flag: benchLoop(7, 2000, 100, () => pGuardNoFlag(guardrailCtx)),
    eval_k8s: benchLoop(7, 2000, 100, () => pK8s(k8sCtx)),
  };
}

// 3. ReDoS Catastrophic Backtracking Duel: ^(a+)+b$ across N = 16, 20, 22, 24 (+ 28 for NFA engines)
const jsRe = new RegExp("^(a+)+b$");
const pRedosCelJs = celJsEnv ? celJsEnv.parse("!s.matches('^(a+)+b$')") : null;
const redosCurve = [];
for (const n of [16, 20, 22, 24, 28]) {
  const evil = "a".repeat(n) + "!";
  const entry = { n_a: n };

  // moon-cel WasmGC (always fast, run averaged batch)
  entry.moon_wasmgc_us = benchLoop(7, 200, 20, () => hRedos.eval({ s: evil }).value_json).median_us;
  // cel-go Wasm (always fast, run averaged batch)
  entry.cel_go_wasm_us = benchLoop(7, 100, 10, () => celGoWasm.evalRedosVar(evil)).median_us;

  if (n <= 24) {
    const jsReps = n <= 20 ? 5 : 3;
    const jsSamples = [];
    for (let r = 0; r < jsReps; r++) {
      const t0 = performance.now();
      const matched = jsRe.test(evil);
      const dt = (performance.now() - t0) * 1000;
      if (matched) throw new Error("unexpected match");
      jsSamples.push(dt);
    }
    entry.v8_js_regexp_us = stats(jsSamples).median_us;

    if (pRedosCelJs) {
      const cjSamples = [];
      for (let r = 0; r < jsReps; r++) {
        const t0 = performance.now();
        const ok = pRedosCelJs({ s: evil });
        const dt = (performance.now() - t0) * 1000;
        if (!ok) throw new Error("unexpected cel-js redos result");
        cjSamples.push(dt);
      }
      entry.cel_js_us = stats(cjSamples).median_us;
    }
  } else {
    entry.v8_js_regexp_us = null; // exponential (~16x of N=24 => >2.1 seconds)
    entry.cel_js_us = null;
  }
  redosCurve.push(entry);
}

console.log(JSON.stringify({
  arena: arenaResults,
  ffi: ffiResults,
  cel_js: celJsResults,
  redos_curve: redosCurve,
}, null, 2));
process.exit(0);
'''


def find_go_bin() -> str:
    for cand in ["/opt/homebrew/bin/go", shutil.which("go") or ""]:
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    raise FileNotFoundError("Could not locate 'go' binary (checked /opt/homebrew/bin/go and PATH)")


def find_node_bin() -> str:
    node = shutil.which("node")
    if not node:
        raise FileNotFoundError("Could not locate 'node' binary in PATH")
    return node


def find_moon_bin() -> str | None:
    exe_name = "moon.exe" if os.name == "nt" else "moon"
    which_moon = shutil.which(exe_name) or shutil.which("moon")
    if which_moon and os.path.isfile(which_moon) and os.access(which_moon, os.X_OK):
        return which_moon
    candidates: list[Path] = []
    if os.environ.get("MOON_HOME"):
        candidates.append(Path(os.environ["MOON_HOME"]))
    candidates.append(Path.home() / ".moon")
    if pwd is not None and hasattr(os, "getuid"):
        try:
            candidates.append(Path(pwd.getpwuid(os.getuid()).pw_dir) / ".moon")
        except (KeyError, OSError):
            pass
    for home in candidates:
        cand = home / "bin" / exe_name
        if cand.is_file() and (os.name == "nt" or os.access(cand, os.X_OK)):
            return str(cand)
    return None


def run_cmd(cmd: list[str], cwd: Path, env: dict[str, str] | None = None, timeout: int = 180) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=timeout,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\n"
            f"CWD: {cwd}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
        )
    return proc.stdout


def gzip_size(path: Path) -> int:
    return len(gzip.compress(path.read_bytes(), compresslevel=9))


def read_moon_mod_version() -> str:
    text = (REPO_ROOT / "moon.mod").read_text(encoding="utf-8")
    m = re.search(r'^\s*version\s*=\s*"([^"]+)"', text, re.MULTILINE)
    if not m:
        raise RuntimeError(f"Could not parse version from {REPO_ROOT / 'moon.mod'}")
    return m.group(1)


def collect_env_info(go_bin: str, node_bin: str) -> dict[str, Any]:
    go_ver = run_cmd([go_bin, "version"], REPO_ROOT).strip()
    node_ver = run_cmd([node_bin, "-v"], REPO_ROOT).strip()
    cpu = platform.processor() or platform.machine()
    ram_gb: float | None = None
    os_str = f"{platform.system()} {platform.release()} ({platform.machine()})"
    if platform.system() == "Darwin":
        try:
            cpu = run_cmd(["sysctl", "-n", "machdep.cpu.brand_string"], REPO_ROOT).strip()
            mem_bytes = int(run_cmd(["sysctl", "-n", "hw.memsize"], REPO_ROOT).strip())
            ram_gb = round(mem_bytes / (1024 ** 3), 1)
            prod_ver = run_cmd(["sw_vers", "-productVersion"], REPO_ROOT).strip()
            build_ver = run_cmd(["sw_vers", "-buildVersion"], REPO_ROOT).strip()
            os_str = f"macOS {prod_ver} ({build_ver}, {platform.machine()})"
        except Exception:
            pass
    moon_ver = "unknown"
    moon_bin = find_moon_bin()
    if moon_bin:
        try:
            lines = [ln.strip() for ln in run_cmd([moon_bin, "version", "--all"], REPO_ROOT).splitlines() if ln.strip()]
            moon_ver = "; ".join(lines[:2])
        except Exception:
            pass
    load_avg_1m: float | None = None
    if hasattr(os, "getloadavg"):
        try:
            load_avg_1m = round(os.getloadavg()[0], 2)
        except OSError:
            pass
    return {
        "moon_cel_version": read_moon_mod_version(),
        "cpu": cpu,
        "ram_gb": ram_gb,
        "os": os_str,
        "load_avg_1m": load_avg_1m,
        "go_version": go_ver,
        "node_version": node_ver,
        "python_version": platform.python_version(),
        "moon_version": moon_ver,
        "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }


def run_moon_native_bench(no_moon_build: bool) -> dict[str, Any]:
    exe = REPO_ROOT / "_build" / "native" / "release" / "bench" / "moon_cel.blackbox_test.exe"
    if not no_moon_build:
        moon_bin = find_moon_bin()
        if not moon_bin:
            raise FileNotFoundError("moon CLI not found to build native benchmark binary.")
        run_cmd([moon_bin, "bench", "--release", "--target", "native", "--build-only"], REPO_ROOT, timeout=240)
    if not exe.is_file():
        raise FileNotFoundError(
            f"Prebuilt native bench binary not found at {exe} and --no-moon-build was set."
        )

    raw_out = run_cmd([str(exe), "moon_cel_bench_test.mbt:0-8"], REPO_ROOT, timeout=120)
    names = [
        "compile_full",
        "eval_guardrail_preparsed",
        "eval_guardrail_json",
        "eval_k8s_comprehension",
        "eval_scale_n200_regex",
        "eval_partial_residual_ast",
        "regex_direct_redos_30a",
        "eval_kleene_absorption",
    ]
    parsed: dict[str, Any] = {}
    for line in raw_out.splitlines():
        line = line.strip()
        if not line.startswith('{"type":"result"'):
            continue
        rec = json.loads(line)
        idx = int(rec["index"])
        msg = rec["message"]
        m = re.search(r"@BATCH_BENCH\s+(\{.*\})", msg)
        if not m:
            continue
        summary = json.loads(m.group(1))["summaries"][0]
        key = names[idx] if idx < len(names) else f"bench_{idx}"
        parsed[key] = {
            "mean_us": round(float(summary["mean"]), 3),
            "median_us": round(float(summary["median"]), 3),
            "min_us": round(float(summary["min"]), 3),
            "max_us": round(float(summary["max"]), 3),
            "std_dev_us": round(float(summary["std_dev"]), 3),
            "iters": int(summary["batch_size"]) * int(summary["runs"]),
        }
    if len(parsed) != len(names):
        raise RuntimeError(f"Expected {len(names)} MoonBit native bench results, got {len(parsed)}")
    return parsed


def find_go_wasm_exec(go_bin: str) -> Path:
    goroot = Path(run_cmd([go_bin, "env", "GOROOT"], REPO_ROOT).strip())
    for rel in ["lib/wasm/wasm_exec.js", "misc/wasm/wasm_exec.js"]:
        cand = goroot / rel
        if cand.is_file():
            return cand
    raise FileNotFoundError(f"Could not find wasm_exec.js under GOROOT={goroot}")


def setup_go_workspace(tmp_dir: Path, go_bin: str) -> tuple[str, Path, Path, Path]:
    go_dir = tmp_dir / "go_bench"
    go_dir.mkdir(parents=True, exist_ok=True)
    run_cmd([go_bin, "mod", "init", "extbench"], go_dir)
    run_cmd([go_bin, "get", "cel.dev/cel-go@latest"], go_dir, timeout=180)
    (go_dir / "native_bench.go").write_text(GO_NATIVE_SRC, encoding="utf-8")
    (go_dir / "wasm_bench.go").write_text(GO_WASM_SRC, encoding="utf-8")
    run_cmd([go_bin, "mod", "tidy"], go_dir, timeout=180)

    go_mod = (go_dir / "go.mod").read_text(encoding="utf-8")
    m = re.search(r"cel\.dev/cel-go\s+(v[^\s]+)", go_mod)
    cel_go_ver = m.group(1) if m else "unknown"

    native_bin = go_dir / "cel_go_native_bench"
    run_cmd([go_bin, "build", "-ldflags=-s -w", "-o", str(native_bin), "native_bench.go"], go_dir, timeout=180)

    wasm_env = os.environ.copy()
    wasm_env["GOOS"] = "js"
    wasm_env["GOARCH"] = "wasm"
    wasm_stripped = go_dir / "cel_go_stripped.wasm"
    wasm_default = go_dir / "cel_go_default.wasm"
    run_cmd(
        [go_bin, "build", "-ldflags=-s -w", "-o", str(wasm_stripped), "wasm_bench.go"],
        go_dir,
        env=wasm_env,
        timeout=180,
    )
    run_cmd(
        [go_bin, "build", "-o", str(wasm_default), "wasm_bench.go"],
        go_dir,
        env=wasm_env,
        timeout=180,
    )
    return cel_go_ver, native_bin, wasm_stripped, wasm_default


def setup_cel_js_workspace(tmp_dir: Path, skip_cel_js: bool) -> Path | None:
    if skip_cel_js:
        return None
    npm_bin = shutil.which("npm")
    if not npm_bin:
        return None
    js_dir = tmp_dir / "cel_js_bench"
    js_dir.mkdir(parents=True, exist_ok=True)
    try:
        run_cmd([npm_bin, "init", "-y"], js_dir, timeout=60)
        run_cmd([npm_bin, "install", "--no-audit", "--no-fund", "@marcbachmann/cel-js"], js_dir, timeout=120)
        return js_dir
    except Exception as exc:
        print(f"[warn] Skipping @marcbachmann/cel-js setup: {exc}", file=sys.stderr)
        return None


def measure_cold_starts(
    node_bin: str,
    tmp_dir: Path,
    moon_gc_path: Path,
    moon_w1_path: Path,
    cel_go_wasm_path: Path,
    wasm_exec_path: Path,
    runs: int = 5,
) -> dict[str, Any]:
    script = tmp_dir / "cold_start.cjs"
    script.write_text(NODE_COLD_START_JS, encoding="utf-8")

    def sample(mode: str, wasm_path: Path) -> dict[str, Any]:
        times: list[float] = []
        meta: dict[str, Any] = {}
        for _ in range(runs):
            out = run_cmd([node_bin, str(script), mode, str(wasm_path), str(wasm_exec_path)], tmp_dir, timeout=60)
            rec = json.loads(out.strip().splitlines()[-1])
            times.append(float(rec["cold_start_ms"]))
            meta = rec
        return {
            "runs": runs,
            "median_ms": round(statistics.median(times), 3),
            "mean_ms": round(statistics.mean(times), 3),
            "min_ms": round(min(times), 3),
            "max_ms": round(max(times), 3),
            "imports": int(meta["imports"]),
            "exports": int(meta["exports"]),
            "import_names": meta.get("import_names", []),
        }

    return {
        "moon_wasmgc": sample("moon_wasm", moon_gc_path),
        "moon_wasm1": sample("moon_wasm", moon_w1_path),
        "cel_go_wasm": sample("cel_go_wasm", cel_go_wasm_path),
    }


def fmt_us(v: float) -> str:
    if v >= 100_000:
        return f"{v / 1000.0:.1f} ms"
    if v >= 1_000:
        return f"{v / 1000.0:.2f} ms"
    if v >= 100:
        return f"{v:.0f} µs"
    if v >= 10:
        return f"{v:.1f} µs"
    return f"{v:.2f} µs"


def fmt_size(num_bytes: int) -> str:
    kib = num_bytes / 1024.0
    if kib >= 1024.0:
        return f"{kib / 1024.0:.2f} MiB"
    return f"{kib:.1f} KiB"


def generate_svg(results: dict[str, Any]) -> str:
    env = results["environment"]
    sizes = results["artifacts"]
    cold = results["cold_start"]
    moon_nat = results["native"]["moon_cel"]
    go_nat = results["native"]["cel_go"]
    node_res = results["node_v24"]
    arena = node_res["arena"]
    ffi = node_res["ffi"]
    redos_curve = node_res["redos_curve"]
    cel_go_ver = results["cel_go_version"]
    cel_js_ver = (node_res.get("cel_js") or {}).get("version", "n/a")
    moon_cel_ver = results.get("moon_cel_version") or env.get("moon_cel_version") or read_moon_mod_version()
    node_major = env["node_version"].split(".")[0]

    gc_raw = sizes["moon_wasmgc"]["raw_bytes"]
    gc_gz = sizes["moon_wasmgc"]["gzip_bytes"]
    w1_raw = sizes["moon_wasm1"]["raw_bytes"]
    w1_gz = sizes["moon_wasm1"]["gzip_bytes"]
    go_raw = sizes["cel_go_wasm_stripped"]["raw_bytes"]
    go_gz = sizes["cel_go_wasm_stripped"]["gzip_bytes"]
    go_glue = sizes["go_wasm_exec_js"]["raw_bytes"]

    raw_ratio = go_raw / gc_raw
    gz_ratio = go_gz / gc_gz
    cold_gc = cold["moon_wasmgc"]["median_ms"]
    cold_go = cold["cel_go_wasm"]["median_ms"]
    cold_ratio = cold_go / cold_gc
    go_imports = cold["cel_go_wasm"]["imports"]

    w, h = 1200, 840
    lines: list[str] = []
    a = lines.append

    a(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-label="moon-cel External Benchmarks vs cel-go and cel-js">')
    a("  <defs>")
    a('    <linearGradient id="bgGrad" x1="0" y1="0" x2="1" y2="1">')
    a('      <stop offset="0%" stop-color="#0d1117"/>')
    a('      <stop offset="100%" stop-color="#111827"/>')
    a("    </linearGradient>")
    a('    <linearGradient id="emeraldBar" x1="0" y1="0" x2="1" y2="0">')
    a('      <stop offset="0%" stop-color="#059669"/>')
    a('      <stop offset="100%" stop-color="#34d399"/>')
    a("    </linearGradient>")
    a('    <linearGradient id="cyanBar" x1="0" y1="0" x2="1" y2="0">')
    a('      <stop offset="0%" stop-color="#0284c7"/>')
    a('      <stop offset="100%" stop-color="#38bdf8"/>')
    a("    </linearGradient>")
    a('    <linearGradient id="amberBar" x1="0" y1="0" x2="1" y2="0">')
    a('      <stop offset="0%" stop-color="#d97706"/>')
    a('      <stop offset="100%" stop-color="#fbbf24"/>')
    a("    </linearGradient>")
    a('    <linearGradient id="roseBar" x1="0" y1="0" x2="1" y2="0">')
    a('      <stop offset="0%" stop-color="#e11d48"/>')
    a('      <stop offset="100%" stop-color="#fb7185"/>')
    a("    </linearGradient>")
    a("  </defs>")

    # Explicit opaque card so SVG is crisp on both GitHub Light Mode and Dark Mode
    a(f'  <rect x="0.5" y="0.5" width="{w - 1}" height="{h - 1}" rx="14" fill="url(#bgGrad)" stroke="#30363d" stroke-width="1"/>')

    font = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif"
    mono = "ui-monospace, SFMono-Regular, 'SF Mono', Menlo, Consolas, monospace"

    # Header
    a(f'  <text x="28" y="40" fill="#f0f6fc" font-family="{font}" font-size="21" font-weight="700">moon-cel v{xml_escape(moon_cel_ver)} — External Benchmarks vs Google cel-go &amp; cel-js</text>')
    subtitle = (
        f"Live-measured on {env['cpu']} • {env['go_version'].split()[2]} (cel.dev/cel-go {cel_go_ver}) • "
        f"Node {env['node_version']} (@marcbachmann/cel-js v{cel_js_ver}) • Lower is better"
    )
    a(f'  <text x="28" y="62" fill="#8b949e" font-family="{font}" font-size="12.5">{xml_escape(subtitle)}</text>')

    # 4 KPI pills (total width = 4*274 + 3*16 = 1144, x=28..1172)
    cold_ratio_txt = f"{cold_ratio:.1f}×"
    cold_go_txt = f"{cold_go:.0f} ms" if cold_go >= 100 else f"{cold_go:.1f} ms"
    kpis = [
        (f"{raw_ratio:.1f}× Smaller Wasm", f"{fmt_size(gc_raw)} vs {fmt_size(go_raw)}", "#10b981"),
        (f"{gz_ratio:.1f}× Smaller Gzip", f"{fmt_size(gc_gz)} vs {fmt_size(go_gz)}", "#34d399"),
        (f"0 vs {go_imports} Host Imports", f"0 B glue vs {fmt_size(go_glue)} wasm_exec.js", "#38bdf8"),
        (f"{cold_ratio_txt} Faster Cold Start", f"{cold_gc:.1f} ms vs {cold_go_txt} (Node {node_major})", "#fbbf24"),
    ]
    pill_w = 274
    pill_gap = 16
    for idx, (k_title, k_sub, accent) in enumerate(kpis):
        px = 28 + idx * (pill_w + pill_gap)
        py = 76
        a(f'  <rect x="{px}" y="{py}" width="{pill_w}" height="52" rx="9" fill="#161b22" stroke="#30363d" stroke-width="1"/>')
        a(f'  <rect x="{px}" y="{py}" width="4" height="52" rx="2" fill="{accent}"/>')
        a(f'  <text x="{px + 14}" y="{py + 23}" fill="{accent}" font-family="{font}" font-size="14.5" font-weight="700">{xml_escape(k_title)}</text>')
        a(f'  <text x="{px + 14}" y="{py + 42}" fill="#c9d1d9" font-family="{mono}" font-size="11">{xml_escape(k_sub)}</text>')

    # Helper to draw a panel box
    def draw_panel(x: int, y: int, pw: int, ph: int, title: str, sub: str) -> None:
        a(f'  <rect x="{x}" y="{y}" width="{pw}" height="{ph}" rx="10" fill="#161b22" stroke="#30363d" stroke-width="1"/>')
        a(f'  <text x="{x + 18}" y="{y + 26}" fill="#f0f6fc" font-family="{font}" font-size="14" font-weight="700">{xml_escape(title)}</text>')
        a(f'  <text x="{x + 18}" y="{y + 44}" fill="#8b949e" font-family="{font}" font-size="11">{xml_escape(sub)}</text>')

    # ------------------------------------------------------------------
    # PANEL 1 (Top-Left): Wasm Binary Size & Cold Startup
    # ------------------------------------------------------------------
    p1x, p1y, p1w, p1h = 28, 144, 564, 316
    draw_panel(p1x, p1y, p1w, p1h, f"1. WebAssembly Size & Cold Start (Node {node_major})", "Stripped Go Wasm (-s -w) vs 0-import MoonBit WasmGC & Wasm 1.0")

    p1_groups = [
        (
            "Raw .wasm Binary",
            [
                ("moon-cel WasmGC (0 imp)", gc_raw, f"{fmt_size(gc_raw)}", "url(#emeraldBar)"),
                ("moon-cel Wasm 1.0 (0 imp)", w1_raw, f"{fmt_size(w1_raw)}", "url(#cyanBar)"),
                (f"cel-go Go Wasm ({go_imports} imp)", go_raw, f"{fmt_size(go_raw)} ({raw_ratio:.1f}×)", "url(#amberBar)"),
            ],
        ),
        (
            "Gzip -9 Transfer",
            [
                ("moon-cel WasmGC", gc_gz, f"{fmt_size(gc_gz)}", "url(#emeraldBar)"),
                ("moon-cel Wasm 1.0", w1_gz, f"{fmt_size(w1_gz)}", "url(#cyanBar)"),
                ("cel-go Go Wasm", go_gz, f"{fmt_size(go_gz)} ({gz_ratio:.1f}×)", "url(#amberBar)"),
            ],
        ),
        (
            "Cold Start (1 env + 1 policy)",
            [
                ("moon-cel WasmGC", cold_gc, f"{cold_gc:.1f} ms", "url(#emeraldBar)"),
                ("cel-go Go Wasm + glue", cold_go, f"{cold_go_txt} ({cold_ratio_txt})", "url(#amberBar)"),
            ],
        ),
    ]
    cy = p1y + 68
    bar_x = p1x + 184
    bar_max_w = 244
    for g_title, rows in p1_groups:
        a(f'  <text x="{p1x + 18}" y="{cy}" fill="#79c0ff" font-family="{font}" font-size="11" font-weight="600">{xml_escape(g_title)}</text>')
        cy += 8
        g_max = max(val for _, val, _, _ in rows)
        for label, val, val_txt, fill in rows:
            bw = max(5.0, (val / g_max) * bar_max_w)
            a(f'  <text x="{bar_x - 10}" y="{cy + 12}" text-anchor="end" fill="#c9d1d9" font-family="{font}" font-size="11">{xml_escape(label)}</text>')
            a(f'  <rect x="{bar_x}" y="{cy + 2}" width="{bar_max_w}" height="13" rx="3" fill="#21262d"/>')
            a(f'  <rect x="{bar_x}" y="{cy + 2}" width="{bw:.1f}" height="13" rx="3" fill="{fill}"/>')
            a(f'  <text x="{bar_x + bar_max_w + 10}" y="{cy + 12}" fill="#e6edf3" font-family="{mono}" font-size="10.5">{xml_escape(val_txt)}</text>')
            cy += 21
        cy += 11

    # ------------------------------------------------------------------
    # PANEL 2 (Top-Right): Native Release — moon-cel vs cel-go
    # ------------------------------------------------------------------
    p2x, p2y, p2w, p2h = 608, 144, 564, 316
    draw_panel(p2x, p2y, p2w, p2h, "2. Native Release: moon-cel vs cel-go", "Apple M4 arm64 • Identical expressions • Median µs/op (per-row scale)")

    # Legend clearly separated to the right of short title
    a(f'  <rect x="{p2x + 366}" y="{p2y + 16}" width="10" height="10" rx="2" fill="url(#emeraldBar)"/>')
    a(f'  <text x="{p2x + 380}" y="{p2y + 25}" fill="#c9d1d9" font-family="{font}" font-size="10.5">moon-cel</text>')
    a(f'  <rect x="{p2x + 444}" y="{p2y + 16}" width="10" height="10" rx="2" fill="url(#amberBar)"/>')
    a(f'  <text x="{p2x + 458}" y="{p2y + 25}" fill="#c9d1d9" font-family="{font}" font-size="10.5">cel-go {xml_escape(cel_go_ver)}</text>')

    nat_rows = [
        ("Compile Pipeline", moon_nat["compile_full"]["median_us"], go_nat["compile_full"]["median_us"]),
        ("Partial + Residual", moon_nat["eval_partial_residual_ast"]["median_us"], go_nat["eval_partial_residual_ast"]["median_us"]),
        ("Guardrail (JSON)", moon_nat["eval_guardrail_json"]["median_us"], go_nat["eval_guardrail_json"]["median_us"]),
        ("Scale N=200 Regex", moon_nat["eval_scale_n200_regex"]["median_us"], go_nat["eval_scale_n200_regex"]["median_us"]),
        ("K8s Comp. + .?", moon_nat["eval_k8s_comprehension"]["median_us"], go_nat["eval_k8s_comprehension"]["median_us"]),
        ("Guardrail (parsed)", moon_nat["eval_guardrail_preparsed"]["median_us"], go_nat["eval_guardrail_preparsed"]["median_us"]),
    ]
    cy = p2y + 62
    bx2 = p2x + 134
    bw2 = 250
    for label, m_us, g_us in nat_rows:
        rmax = max(m_us, g_us)
        mw = max(6.0, (m_us / rmax) * bw2)
        gw = max(6.0, (g_us / rmax) * bw2)
        ratio = g_us / m_us
        badge = f"{ratio:.1f}× faster" if ratio >= 1.05 else (f"{1.0/ratio:.1f}× Go" if ratio <= 0.95 else "parity")
        badge_col = "#34d399" if ratio >= 1.05 else ("#fbbf24" if ratio <= 0.95 else "#79c0ff")

        a(f'  <text x="{bx2 - 10}" y="{cy + 16}" text-anchor="end" fill="#e6edf3" font-family="{font}" font-size="11" font-weight="600">{xml_escape(label)}</text>')
        a(f'  <rect x="{bx2}" y="{cy}" width="{bw2}" height="12" rx="3" fill="#21262d"/>')
        a(f'  <rect x="{bx2}" y="{cy}" width="{mw:.1f}" height="12" rx="3" fill="url(#emeraldBar)"/>')
        a(f'  <text x="{bx2 + bw2 + 10}" y="{cy + 10}" fill="#34d399" font-family="{mono}" font-size="10.5">{fmt_us(m_us)}</text>')
        a(f'  <rect x="{bx2}" y="{cy + 15}" width="{bw2}" height="12" rx="3" fill="#21262d"/>')
        a(f'  <rect x="{bx2}" y="{cy + 15}" width="{gw:.1f}" height="12" rx="3" fill="url(#amberBar)"/>')
        a(f'  <text x="{bx2 + bw2 + 10}" y="{cy + 25}" fill="#fbbf24" font-family="{mono}" font-size="10.5">{fmt_us(g_us)}</text>')
        a(f'  <text x="{p2x + p2w - 16}" y="{cy + 17}" text-anchor="end" fill="{badge_col}" font-family="{mono}" font-size="10.5" font-weight="700">{xml_escape(badge)}</text>')
        cy += 40

    # ------------------------------------------------------------------
    # PANEL 3 (Bottom-Left): Node Wasm Latency (moon-cel WasmGC vs cel-go Wasm)
    # ------------------------------------------------------------------
    p3x, p3y, p3w, p3h = 28, 476, 564, 316
    draw_panel(p3x, p3y, p3w, p3h, f"3. Node {node_major} Wasm: WasmGC vs Go Wasm", "Median µs/op • In-Wasm Arena (W0–W4) + JS↔Wasm JSON FFI (per-row scale)")

    a(f'  <rect x="{p3x + 372}" y="{p3y + 16}" width="10" height="10" rx="2" fill="url(#emeraldBar)"/>')
    a(f'  <text x="{p3x + 386}" y="{p3y + 25}" fill="#c9d1d9" font-family="{font}" font-size="10.5">WasmGC</text>')
    a(f'  <rect x="{p3x + 450}" y="{p3y + 16}" width="10" height="10" rx="2" fill="url(#amberBar)"/>')
    a(f'  <text x="{p3x + 464}" y="{p3y + 25}" fill="#c9d1d9" font-family="{font}" font-size="10.5">cel-go Wasm</text>')

    wasm_rows = [
        ("W0 Compile", arena["w0_compile"]["moon_wasmgc"]["median_us"], arena["w0_compile"]["cel_go_wasm"]["median_us"]),
        ("W1 Guardrail", arena["w1_guardrail"]["moon_wasmgc"]["median_us"], arena["w1_guardrail"]["cel_go_wasm"]["median_us"]),
        ("W2 K8s + .?", arena["w2_k8s"]["moon_wasmgc"]["median_us"], arena["w2_k8s"]["cel_go_wasm"]["median_us"]),
        ("W3 Partial Eval", arena["w3_partial"]["moon_wasmgc"]["median_us"], arena["w3_partial"]["cel_go_wasm"]["median_us"]),
        ("W4 ReDoS+Ext", arena["w4_redos_ext"]["moon_wasmgc"]["median_us"], arena["w4_redos_ext"]["cel_go_wasm"]["median_us"]),
        ("JSON FFI Guard.", ffi["guardrail_json"]["moon_wasmgc_sdk"]["median_us"], ffi["guardrail_json"]["cel_go_wasm_ffi"]["median_us"]),
    ]
    cy = p3y + 62
    bx3 = p3x + 128
    bw3 = 256
    for label, m_us, g_us in wasm_rows:
        rmax = max(m_us, g_us)
        mw = max(6.0, (m_us / rmax) * bw3)
        gw = max(6.0, (g_us / rmax) * bw3)
        ratio = g_us / m_us
        badge = f"{ratio:.0f}× faster" if ratio >= 10 else (f"{ratio:.1f}× faster" if ratio >= 1.05 else f"{1.0/ratio:.1f}× Go")
        badge_col = "#34d399" if ratio >= 1.05 else "#fbbf24"

        a(f'  <text x="{bx3 - 10}" y="{cy + 16}" text-anchor="end" fill="#e6edf3" font-family="{font}" font-size="11" font-weight="600">{xml_escape(label)}</text>')
        a(f'  <rect x="{bx3}" y="{cy}" width="{bw3}" height="12" rx="3" fill="#21262d"/>')
        a(f'  <rect x="{bx3}" y="{cy}" width="{mw:.1f}" height="12" rx="3" fill="url(#emeraldBar)"/>')
        a(f'  <text x="{bx3 + bw3 + 10}" y="{cy + 10}" fill="#34d399" font-family="{mono}" font-size="10.5">{fmt_us(m_us)}</text>')
        a(f'  <rect x="{bx3}" y="{cy + 15}" width="{bw3}" height="12" rx="3" fill="#21262d"/>')
        a(f'  <rect x="{bx3}" y="{cy + 15}" width="{gw:.1f}" height="12" rx="3" fill="url(#amberBar)"/>')
        a(f'  <text x="{bx3 + bw3 + 10}" y="{cy + 25}" fill="#fbbf24" font-family="{mono}" font-size="10.5">{fmt_us(g_us)}</text>')
        a(f'  <text x="{p3x + p3w - 16}" y="{cy + 17}" text-anchor="end" fill="{badge_col}" font-family="{mono}" font-size="10.5" font-weight="700">{xml_escape(badge)}</text>')
        cy += 40

    # ------------------------------------------------------------------
    # PANEL 4 (Bottom-Right): ReDoS Immunity Log-Scale Chart
    # ------------------------------------------------------------------
    p4x, p4y, p4w, p4h = 608, 476, 564, 316
    draw_panel(p4x, p4y, p4w, p4h, "4. ReDoS Immunity: ^(a+)+b$ on 'a'×24 + '!' (Log Scale)", "Linear-time Thompson/RE2 NFA vs Exponential V8 JS RegExp backtracking")

    n24 = next(r for r in redos_curve if r["n_a"] == 24)
    redos_bars = [
        ("cel-go Native (RE2, N=24)", go_nat["eval_cel_redos_24a"]["median_us"], "url(#cyanBar)", "#38bdf8"),
        ("moon-cel Native (NFA, N=30)", moon_nat["regex_direct_redos_30a"]["median_us"], "url(#emeraldBar)", "#34d399"),
        ("moon-cel WasmGC (NFA, N=24)", n24["moon_wasmgc_us"], "url(#emeraldBar)", "#34d399"),
        ("cel-go Go Wasm (RE2, N=24)", n24["cel_go_wasm_us"], "url(#cyanBar)", "#38bdf8"),
        ("V8 JS RegExp (Backtrack, N=24)", n24["v8_js_regexp_us"], "url(#roseBar)", "#fb7185"),
    ]
    if n24.get("cel_js_us") is not None:
        redos_bars.append(("@marcbachmann/cel-js (N=24)", n24["cel_js_us"], "url(#roseBar)", "#fb7185"))

    bx4 = p4x + 206
    bw4 = 264
    log_min = 0.0  # 10^0 = 1 us
    log_max = 6.0  # 10^6 = 1,000,000 us = 1s

    # Log gridlines
    grid_top = p4y + 64
    grid_bot = p4y + 264
    for exp_val, tick_lbl in [(0, "1µs"), (1, "10µs"), (2, "100µs"), (3, "1ms"), (4, "10ms"), (5, "100ms"), (6, "1s")]:
        gx = bx4 + ((exp_val - log_min) / (log_max - log_min)) * bw4
        a(f'  <line x1="{gx:.1f}" y1="{grid_top}" x2="{gx:.1f}" y2="{grid_bot}" stroke="#30363d" stroke-width="1" stroke-dasharray="2,3"/>')
        a(f'  <text x="{gx:.1f}" y="{grid_bot + 15}" text-anchor="middle" fill="#8b949e" font-family="{mono}" font-size="9.5">{tick_lbl}</text>')

    cy = grid_top + 8
    step_y = 32
    for label, val_us, fill, txt_col in redos_bars:
        lv = max(log_min, min(log_max, math.log10(max(val_us, 1.0))))
        bar_w = max(5.0, ((lv - log_min) / (log_max - log_min)) * bw4)
        a(f'  <text x="{bx4 - 10}" y="{cy + 13}" text-anchor="end" fill="#c9d1d9" font-family="{font}" font-size="10.5">{xml_escape(label)}</text>')
        a(f'  <rect x="{bx4}" y="{cy + 2}" width="{bar_w:.1f}" height="15" rx="3" fill="{fill}"/>')
        a(f'  <text x="{bx4 + bw4 + 10}" y="{cy + 13}" fill="{txt_col}" font-family="{mono}" font-size="10.5" font-weight="600">{fmt_us(val_us)}</text>')
        cy += step_y

    if n24.get("cel_js_us") is not None:
        redos_mult = n24["cel_js_us"] / n24["moon_wasmgc_us"]
        note = f"At N=24, moon-cel WasmGC is {redos_mult:,.0f}× faster than @marcbachmann/cel-js (O(N) vs O(2^N))."
    else:
        redos_mult = n24["v8_js_regexp_us"] / n24["moon_wasmgc_us"]
        note = f"At N=24, moon-cel WasmGC is {redos_mult:,.0f}× faster than V8 JS RegExp (O(N) vs O(2^N))."
    a(f'  <text x="{p4x + 18}" y="{p4y + p4h - 12}" fill="#8b949e" font-family="{font}" font-size="10.5">{xml_escape(note)}</text>')

    # Footer
    footer = f"Reproduce: python3 scripts/bench_external.py --write-svg  •  Measured {env['timestamp_utc']}  •  All engines verified for identical outputs"
    a(f'  <text x="{w / 2:.0f}" y="{h - 14}" text-anchor="middle" fill="#6e7681" font-family="{mono}" font-size="10.5">{xml_escape(footer)}</text>')
    a("</svg>")
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Run real external benchmarks for XinOrigin/moon_cel.")
    parser.add_argument("--tmp-dir", type=Path, default=DEFAULT_TMP_DIR, help="Temporary workspace for Go/npm harnesses")
    parser.add_argument("--no-moon-build", action="store_true", help="Reuse existing prebuilt native/wasm artifacts without invoking moon")
    parser.add_argument("--skip-cel-js", action="store_true", help="Skip installing/benchmarking @marcbachmann/cel-js")
    parser.add_argument("--cold-runs", type=int, default=5, help="Number of fresh Node.js subprocess cold-start runs")
    parser.add_argument("--output-json", type=Path, default=None, help="Write full JSON benchmark results to path")
    parser.add_argument("--write-svg", action="store_true", help="Write docs/assets/bench_external.svg from measured results")
    parser.add_argument("--render-svg-from", type=Path, default=None, help="Re-render docs/assets/bench_external.svg from an existing JSON result file")
    parser.add_argument("--keep-tmp", action="store_true", help="Keep temporary directory after completion")
    args = parser.parse_args()

    if args.render_svg_from:
        data = json.loads(args.render_svg_from.read_text(encoding="utf-8"))
        SVG_OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
        SVG_OUT_PATH.write_text(generate_svg(data), encoding="utf-8")
        print(f"[ok] Re-rendered SVG chart to {SVG_OUT_PATH}", file=sys.stderr)
        return 0

    go_bin = find_go_bin()
    node_bin = find_node_bin()
    wasm_exec_path = find_go_wasm_exec(go_bin)

    moon_gc_path = REPO_ROOT / "docs" / "moon_cel_arena_gc.wasm"
    moon_w1_path = REPO_ROOT / "docs" / "moon_cel_arena_wasm.wasm"
    moon_js_path = REPO_ROOT / "docs" / "moon_cel_web.js"
    npm_index_path = REPO_ROOT / "npm" / "index.mjs"
    npm_edge_path = REPO_ROOT / "npm" / "edge.mjs"
    for req_path in [moon_gc_path, moon_w1_path, moon_js_path, npm_index_path]:
        if not req_path.is_file():
            raise FileNotFoundError(f"Required artifact missing: {req_path}")

    base_tmp_dir: Path = args.tmp_dir.resolve()
    base_tmp_dir.mkdir(parents=True, exist_ok=True)
    tmp_dir: Path = Path(tempfile.mkdtemp(prefix="moon_cel_bench_", dir=base_tmp_dir))

    try:
        print("[1/6] Capturing hardware and toolchain environment...", file=sys.stderr)
        env_info = collect_env_info(go_bin, node_bin)

        print("[2/6] Running moon-cel Native Release benchmarks...", file=sys.stderr)
        moon_native = run_moon_native_bench(args.no_moon_build)

        print("[3/6] Building and running Google cel.dev/cel-go (Native + Go Wasm)...", file=sys.stderr)
        cel_go_ver, go_native_bin, go_wasm_stripped, go_wasm_default = setup_go_workspace(tmp_dir, go_bin)
        go_native_raw = json.loads(run_cmd([str(go_native_bin)], tmp_dir, timeout=120))
        go_native = {item["name"]: item for item in go_native_raw}

        print("[4/6] Setting up @marcbachmann/cel-js (if enabled)...", file=sys.stderr)
        cel_js_dir = setup_cel_js_workspace(tmp_dir, args.skip_cel_js)

        print("[5/6] Measuring artifact sizes & fresh-process Node.js cold starts...", file=sys.stderr)
        artifacts = {
            "moon_wasmgc": {"raw_bytes": moon_gc_path.stat().st_size, "gzip_bytes": gzip_size(moon_gc_path)},
            "moon_wasm1": {"raw_bytes": moon_w1_path.stat().st_size, "gzip_bytes": gzip_size(moon_w1_path)},
            "moon_js": {"raw_bytes": moon_js_path.stat().st_size, "gzip_bytes": gzip_size(moon_js_path)},
            "moon_npm_wrapper_mjs": {"raw_bytes": npm_index_path.stat().st_size, "gzip_bytes": gzip_size(npm_index_path)},
            "cel_go_wasm_stripped": {"raw_bytes": go_wasm_stripped.stat().st_size, "gzip_bytes": gzip_size(go_wasm_stripped)},
            "cel_go_wasm_default": {"raw_bytes": go_wasm_default.stat().st_size, "gzip_bytes": gzip_size(go_wasm_default)},
            "go_wasm_exec_js": {"raw_bytes": wasm_exec_path.stat().st_size, "gzip_bytes": gzip_size(wasm_exec_path)},
        }
        if npm_edge_path.is_file():
            artifacts["moon_npm_edge_mjs"] = {
                "raw_bytes": npm_edge_path.stat().st_size,
                "gzip_bytes": gzip_size(npm_edge_path),
            }
        cold_start = measure_cold_starts(
            node_bin,
            tmp_dir,
            moon_gc_path,
            moon_w1_path,
            go_wasm_stripped,
            wasm_exec_path,
            runs=args.cold_runs,
        )

        print(f"[6/6] Running Node.js {env_info['node_version']} Arena, JSON FFI, cel-js & ReDoS Duel...", file=sys.stderr)
        node_cfg = tmp_dir / "node_cfg.json"
        node_cfg.write_text(
            json.dumps(
                {
                    "moonGcPath": str(moon_gc_path),
                    "moonW1Path": str(moon_w1_path),
                    "moonJsPath": str(moon_js_path),
                    "npmIndexPath": str(npm_index_path),
                    "celGoWasmPath": str(go_wasm_stripped),
                    "wasmExecPath": str(wasm_exec_path),
                    "celJsDir": str(cel_js_dir) if cel_js_dir else "",
                }
            ),
            encoding="utf-8",
        )
        node_script = tmp_dir / "bench_node.mjs"
        node_script.write_text(NODE_BENCH_MJS, encoding="utf-8")
        node_res = json.loads(run_cmd([node_bin, str(node_script), str(node_cfg)], tmp_dir, timeout=180))

        results: dict[str, Any] = {
            "moon_cel_version": env_info["moon_cel_version"],
            "environment": env_info,
            "cel_go_version": cel_go_ver,
            "artifacts": artifacts,
            "cold_start": cold_start,
            "native": {
                "moon_cel": moon_native,
                "cel_go": go_native,
            },
            "node_v24": node_res,
        }

        if args.output_json:
            args.output_json.parent.mkdir(parents=True, exist_ok=True)
            args.output_json.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
            print(f"[ok] Wrote JSON results to {args.output_json}", file=sys.stderr)

        if args.write_svg:
            SVG_OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
            SVG_OUT_PATH.write_text(generate_svg(results), encoding="utf-8")
            print(f"[ok] Wrote SVG chart to {SVG_OUT_PATH}", file=sys.stderr)

        print(json.dumps(results, indent=2))
        return 0
    finally:
        if not args.keep_tmp:
            shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
