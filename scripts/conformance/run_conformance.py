#!/usr/bin/env python3
"""Run official google/cel-spec conformance tests against XinOrigin/moon_cel.

Reads the compressed conformance corpus (`cases.json.gz`), compiles a temporary
MoonBit JS foreign-library probe against the workspace `XinOrigin/moon_cel`,
executes all runnable test vectors through Node.js, and reports:
  1. Core + Standard Extension + `block_ext` + `type_deductions` + `proto2`/`proto3`/`enums` suites (30 suites, 2,702 cases; regression gate >= 2,698)
  2. Optional / Unimplemented Extension suite: K8s `network_ext` (69 cases)
  3. Transparent corpus accounting across all 32 upstream `.textproto` files (0 files excluded)
"""

from __future__ import annotations

import argparse
import atexit
from collections import Counter
import gzip
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys

try:
    import pwd
except ImportError:
    pwd = None

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_DIR = Path(__file__).resolve().parent
CASES_GZ_PATH = SCRIPT_DIR / "cases.json.gz"
SCHEMAS_JSON_PATH = SCRIPT_DIR / "proto_schemas.json"
TMP_PKG = "_conf_probe_tmp"

# Upstream fixture commit: google/cel-spec v0.26.0 (21ec6f4e52e8d694687ff9ed7408d3eccbb955d7)
# Exported across all 32 .textproto files with proto2/proto3 descriptors registered (0 files excluded wholesale).
CORPUS_SHA256 = "1e4afc7d8ed1a3a3002cc46b68cf36bcdbebde1f755df498e202feb1ef838d0a"
CORE_STD_MIN_PASS = 2698
# Only these successful evaluation values, not all failures under these IDs,
# are the documented exact-vs-lossy numeric comparison divergences.
KNOWN_DIVERGENCE_BOOLS = {
    "comparisons/lt_literal/not_lt_dyn_int_big_lossy_double": True,
    "comparisons/gt_literal/not_gt_dyn_big_double_int": True,
    "comparisons/lte_literal/lte_dyn_big_double_int": False,
    "comparisons/gte_literal/gte_dyn_int_big_lossy_double": False,
}
KNOWN_DIVERGENCE_IDS = frozenset(KNOWN_DIVERGENCE_BOOLS)
OPTIONAL_SUITES = frozenset({"network_ext"})
VALID_ERROR_STAGES = frozenset({"parse", "check", "eval"})

# Upstream google/cel-spec tests/simple/testdata accounting (21ec6f4e52e8d694687ff9ed7408d3eccbb955d7):
UPSTREAM_TEXTPROTO_FILES = 32
PARSED_TEXTPROTO_FILES = 32
EMPTY_STUB_TEXTPROTO_FILES = 1  # unknowns.textproto (0 sections/cases upstream)
EXCLUDED_DESCRIPTOR_FILES = 0
EXCLUDED_DESCRIPTOR_CASES = 0


def classify_skip_reason(reason: object) -> str:
    """Classify skipped conformance cases cleanly into proto, matcher, or container."""
    if not isinstance(reason, str) or not reason:
        return "proto"
    kind = reason.split(":", 1)[0]
    if kind == "unsupported_matcher":
        return "unsupported_matcher"
    if kind in {"proto_container", "binding_proto_object", "proto_type_env", "proto_any", "expect_proto_object"}:
        return "proto"
    if kind == "container":
        container = reason.split(":", 1)[1] if ":" in reason else ""
        return "proto" if container.startswith("cel.expr.conformance.proto") else "container"
    return "proto"

MOON_PKG = """import {
  "moonbitlang/core/double",
  "moonbitlang/core/json",
  "moonbitlang/core/string",
  "XinOrigin/moon_cel" @cel,
  "XinOrigin/moon_cel/ast",
  "XinOrigin/moon_cel/checker",
  "XinOrigin/moon_cel/chrono",
  "XinOrigin/moon_cel/runtime",
}

pkgtype(kind: "foreign_library")
"""

PROBE_MBT = r'''///|
fn decode_tagged(j : Json) -> Result[@runtime.Value, String] {
  match j {
    Object(obj) => {
      let kind = match obj.get("kind") {
        Some(String(s)) => s
        _ => return Err("missing kind")
      }
      match kind {
        "null" => Ok(@runtime.Value::Null)
        "bool" =>
          match obj.get("bool_val") {
            Some(True) => Ok(@runtime.Value::Bool(true))
            _ => Ok(@runtime.Value::Bool(false))
          }
        "int" =>
          match obj.get("val") {
            Some(String(s)) => {
              let n = @string.parse_int64(s) catch {
                _ => return Err("bad int64: " + s)
              }
              Ok(@runtime.Value::Int(n))
            }
            _ => Err("bad int val")
          }
        "uint" =>
          match obj.get("val") {
            Some(String(s)) => {
              let u = @string.parse_uint64(s) catch {
                _ => return Err("bad uint64: " + s)
              }
              Ok(@runtime.Value::Uint(u))
            }
            _ => Err("bad uint val")
          }
        "double" =>
          match obj.get("val") {
            Some(String("NaN")) => Ok(@runtime.Value::Double(@double.not_a_number))
            Some(String("+Inf")) => Ok(@runtime.Value::Double(@double.infinity))
            Some(String("-Inf")) => Ok(@runtime.Value::Double(@double.neg_infinity))
            Some(String(s)) => {
              let d = @string.parse_double(s) catch {
                _ => return Err("bad double: " + s)
              }
              Ok(@runtime.Value::Double(d))
            }
            _ => Err("bad double val")
          }
        "string" =>
          match obj.get("val") {
            Some(String(s)) => Ok(@runtime.Value::String(s))
            _ => Ok(@runtime.Value::String(""))
          }
        "bytes" =>
          match obj.get("val") {
            Some(String(s)) =>
              match @runtime.base64_decode(s) {
                Ok(b) => Ok(@runtime.Value::Bytes(b))
                Err(e) => Err(e.display())
              }
            _ => Ok(@runtime.Value::Bytes(b""))
          }
        "timestamp" =>
          match obj.get("val") {
            Some(String(s)) => {
              let parts : Array[String] = []
              for p in s.split(":") {
                parts.push(p.to_owned())
              }
              if parts.length() != 2 {
                return Err("bad ts: " + s)
              }
              let sec = @string.parse_int64(parts[0]) catch {
                _ => return Err("bad ts sec")
              }
              let ns = @string.parse_int64(parts[1]) catch {
                _ => return Err("bad ts ns")
              }
              match @chrono.Timestamp::new(sec, ns.to_int()) {
                Ok(ts) => Ok(@runtime.Value::Timestamp(ts))
                Err(e) => Err(Debug::to_repr(e).to_string())
              }
            }
            _ => Err("bad ts val")
          }
        "duration" =>
          match obj.get("val") {
            Some(String(s)) => {
              let parts : Array[String] = []
              for p in s.split(":") {
                parts.push(p.to_owned())
              }
              if parts.length() != 2 {
                return Err("bad dur: " + s)
              }
              let sec = @string.parse_int64(parts[0]) catch {
                _ => return Err("bad dur sec")
              }
              let ns = @string.parse_int64(parts[1]) catch {
                _ => return Err("bad dur ns")
              }
              match @chrono.Duration::new(sec, ns.to_int()) {
                Ok(d) => Ok(@runtime.Value::Duration(d))
                Err(e) => Err(Debug::to_repr(e).to_string())
              }
            }
            _ => Err("bad dur val")
          }
        "type" =>
          match obj.get("val") {
            Some(String("int")) => Ok(@runtime.Value::Type(@ast.CelType::Int))
            Some(String("uint")) => Ok(@runtime.Value::Type(@ast.CelType::Uint))
            Some(String("double")) => Ok(@runtime.Value::Type(@ast.CelType::Double))
            Some(String("bool")) => Ok(@runtime.Value::Type(@ast.CelType::Bool))
            Some(String("string")) => Ok(@runtime.Value::Type(@ast.CelType::String))
            Some(String("bytes")) => Ok(@runtime.Value::Type(@ast.CelType::Bytes))
            Some(String("list")) =>
              Ok(@runtime.Value::Type(@ast.CelType::List(@ast.CelType::Dyn)))
            Some(String("map")) =>
              Ok(
                @runtime.Value::Type(
                  @ast.CelType::Map(@ast.CelType::Dyn, @ast.CelType::Dyn),
                ),
              )
            Some(String("null_type")) => Ok(@runtime.Value::Type(@ast.CelType::Null))
            Some(String("type")) => Ok(@runtime.Value::Type(@ast.CelType::Type))
            Some(String("google.protobuf.Timestamp")) =>
              Ok(@runtime.Value::Type(@ast.CelType::Timestamp))
            Some(String("google.protobuf.Duration")) =>
              Ok(@runtime.Value::Type(@ast.CelType::Duration))
            Some(String(other)) => Ok(@runtime.Value::Type(@ast.CelType::Object(other)))
            _ => Err("bad type val")
          }
        "list" => {
          let out : Array[@runtime.Value] = []
          match obj.get("list_val") {
            Some(Array(arr)) =>
              for item in arr {
                match decode_tagged(item) {
                  Ok(v) => out.push(v)
                  Err(e) => return Err(e)
                }
              }
            _ => ()
          }
          Ok(@runtime.Value::List(out))
        }
        "map" => {
          let out : Array[(@runtime.MapKey, @runtime.Value)] = []
          match obj.get("map_val") {
            Some(Array(arr)) =>
              for entry in arr {
                match entry {
                  Object(eobj) => {
                    let kv = match eobj.get("key") {
                      Some(kj) =>
                        match decode_tagged(kj) {
                          Ok(v) => v
                          Err(e) => return Err(e)
                        }
                      None => return Err("missing map key")
                    }
                    let vv = match eobj.get("value") {
                      Some(vj) =>
                        match decode_tagged(vj) {
                          Ok(v) => v
                          Err(e) => return Err(e)
                        }
                      None => return Err("missing map val")
                    }
                    match kv.as_map_key() {
                      Ok(mk) => out.push((mk, vv))
                      Err(e) => return Err(e.display())
                    }
                  }
                  _ => return Err("bad map entry")
                }
              }
            _ => ()
          }
          Ok(@runtime.Value::Map(out))
        }
        "object" => {
          let tname = match obj.get("type_name") {
            Some(String(s)) => s
            _ => return Err("missing object type_name")
          }
          let out : Array[(@runtime.MapKey, @runtime.Value)] = []
          match obj.get("fields") {
            Some(Array(arr)) =>
              for entry in arr {
                match entry {
                  Object(eobj) => {
                    let kv = match eobj.get("key") {
                      Some(kj) =>
                        match decode_tagged(kj) {
                          Ok(v) => v
                          Err(e) => return Err(e)
                        }
                      None => return Err("missing field key")
                    }
                    let vv = match eobj.get("value") {
                      Some(vj) =>
                        match decode_tagged(vj) {
                          Ok(v) => v
                          Err(e) => return Err(e)
                        }
                      None => return Err("missing field val")
                    }
                    match kv.as_map_key() {
                      Ok(mk) => out.push((mk, vv))
                      Err(e) => return Err(e.display())
                    }
                  }
                  _ => return Err("bad object field entry")
                }
              }
            _ => ()
          }
          Ok(@runtime.Value::Object(tname, out))
        }
        other => Err("unsupported tagged kind: " + other)
      }
    }
    _ => Err("tagged value must be object")
  }
}

///|
fn encode_tagged(v : @runtime.Value) -> Json {
  match v {
    @runtime.Value::Null => Json::object(Map([("kind", Json::string("null"))]))
    @runtime.Value::Bool(b) =>
      Json::object(
        Map([("kind", Json::string("bool")), ("bool_val", Json::boolean(b))]),
      )
    @runtime.Value::Int(i) =>
      Json::object(
        Map([("kind", Json::string("int")), ("val", Json::string(i.to_string()))]),
      )
    @runtime.Value::Uint(u) =>
      Json::object(
        Map([
          ("kind", Json::string("uint")),
          ("val", Json::string(u.to_string())),
        ]),
      )
    @runtime.Value::Double(d) => {
      let s = if d != d {
        "NaN"
      } else if d == @double.infinity {
        "+Inf"
      } else if d == @double.neg_infinity {
        "-Inf"
      } else {
        d.to_string()
      }
      Json::object(
        Map([("kind", Json::string("double")), ("val", Json::string(s))]),
      )
    }
    @runtime.Value::String(s) =>
      Json::object(
        Map([("kind", Json::string("string")), ("val", Json::string(s))]),
      )
    @runtime.Value::Bytes(b) =>
      Json::object(
        Map([
          ("kind", Json::string("bytes")),
          ("val", Json::string(@runtime.base64_encode(b[:]))),
        ]),
      )
    @runtime.Value::Timestamp(ts) =>
      Json::object(
        Map([
          ("kind", Json::string("timestamp")),
          ("val", Json::string("\{ts.seconds}:\{ts.nanos}")),
        ]),
      )
    @runtime.Value::Duration(d) =>
      Json::object(
        Map([
          ("kind", Json::string("duration")),
          ("val", Json::string("\{d.seconds}:\{d.nanos}")),
        ]),
      )
    @runtime.Value::Type(t) =>
      Json::object(
        Map([
          ("kind", Json::string("type")),
          ("val", Json::string(t.runtime_display())),
        ]),
      )
    @runtime.Value::List(xs) =>
      Json::object(
        Map([
          ("kind", Json::string("list")),
          ("list_val", Json::array(xs.map(encode_tagged))),
        ]),
      )
    @runtime.Value::Map(entries) => {
      let arr : Array[Json] = []
      for p in entries {
        arr.push(
          Json::object(
            Map([
              ("key", encode_tagged(p.0.to_value())),
              ("value", encode_tagged(p.1)),
            ]),
          ),
        )
      }
      Json::object(
        Map([("kind", Json::string("map")), ("map_val", Json::array(arr))]),
      )
    }
    @runtime.Value::Optional(Some(inner)) =>
      Json::object(
        Map([
          ("kind", Json::string("optional_some")),
          ("inner", encode_tagged(inner)),
        ]),
      )
    @runtime.Value::Optional(None) =>
      Json::object(Map([("kind", Json::string("optional_none"))]))
    @runtime.Value::Object(name, entries) => {
      let arr : Array[Json] = []
      for p in entries {
        arr.push(
          Json::object(
            Map([
              ("key", encode_tagged(p.0.to_value())),
              ("value", encode_tagged(p.1)),
            ]),
          ),
        )
      }
      Json::object(
        Map([
          ("kind", Json::string("object")),
          ("type_name", Json::string(name)),
          ("fields", Json::array(arr)),
        ]),
      )
    }
    @runtime.Value::Unknown(ps) =>
      Json::object(
        Map([
          ("kind", Json::string("unknown")),
          ("val", Json::string(ps.join(","))),
        ]),
      )
  }
}

///|
fn decode_rich_type_spec(j : Json) -> @checker.RichType {
  match j {
    Object(obj) =>
      match obj.get("kind") {
        Some(String("bool")) => @checker.RichType::Basic(@ast.CelType::Bool)
        Some(String("int")) => @checker.RichType::Basic(@ast.CelType::Int)
        Some(String("uint")) => @checker.RichType::Basic(@ast.CelType::Uint)
        Some(String("double")) => @checker.RichType::Basic(@ast.CelType::Double)
        Some(String("string")) => @checker.RichType::Basic(@ast.CelType::String)
        Some(String("bytes")) => @checker.RichType::Basic(@ast.CelType::Bytes)
        Some(String("timestamp")) =>
          @checker.RichType::Basic(@ast.CelType::Timestamp)
        Some(String("duration")) =>
          @checker.RichType::Basic(@ast.CelType::Duration)
        Some(String("null")) => @checker.RichType::Basic(@ast.CelType::Null)
        Some(String("wrapper")) =>
          match obj.get("elem") {
            Some(el) =>
              match decode_rich_type_spec(el) {
                @checker.RichType::Basic(ct) => @checker.RichType::Wrapper(ct)
                other => other
              }
            None => @checker.RichType::Basic(@ast.CelType::Dyn)
          }
        Some(String("message")) =>
          match obj.get("name") {
            Some(String(s)) => @checker.RichType::Basic(@ast.CelType::Object(s))
            _ => @checker.RichType::Basic(@ast.CelType::Dyn)
          }
        Some(String("type")) =>
          match obj.get("elem") {
            Some(el) => @checker.RichType::TypeOf(decode_rich_type_spec(el))
            None => @checker.RichType::TypeOf(@checker.RichType::Basic(@ast.CelType::Dyn))
          }
        Some(String("list")) =>
          match obj.get("elem") {
            Some(el) => @checker.RichType::List(decode_rich_type_spec(el))
            None => @checker.RichType::List(@checker.RichType::Basic(@ast.CelType::Dyn))
          }
        Some(String("map")) => {
          let kt = match obj.get("key") {
            Some(k) => decode_rich_type_spec(k)
            None => @checker.RichType::Basic(@ast.CelType::Dyn)
          }
          let vt = match obj.get("val") {
            Some(v) => decode_rich_type_spec(v)
            None => @checker.RichType::Basic(@ast.CelType::Dyn)
          }
          @checker.RichType::Map(kt, vt)
        }
        Some(String("optional")) =>
          match obj.get("elem") {
            Some(el) => @checker.RichType::Optional(decode_rich_type_spec(el))
            None => @checker.RichType::Optional(@checker.RichType::Basic(@ast.CelType::Dyn))
          }
        Some(String("abstract")) => {
          let aname = match obj.get("name") {
            Some(String(s)) => s
            _ => "abstract"
          }
          let ps : Array[@checker.RichType] = []
          match obj.get("params") {
            Some(Array(arr)) =>
              for p in arr {
                ps.push(decode_rich_type_spec(p))
              }
            _ => ()
          }
          @checker.RichType::Abstract(aname, ps)
        }
        Some(String("type_param")) =>
          match obj.get("name") {
            Some(String(s)) => @checker.RichType::TypeParam(s)
            _ => @checker.RichType::Basic(@ast.CelType::Dyn)
          }
        _ => @checker.RichType::Basic(@ast.CelType::Dyn)
      }
    _ => @checker.RichType::Basic(@ast.CelType::Dyn)
  }
}

///|
let conformance_registry : Ref[@ast.SchemaRegistry] = Ref::new(
  @ast.SchemaRegistry::new(),
)

///|
fn parse_scalar_kind_spec(raw : String) -> @ast.ScalarKind {
  match raw {
    "bool" => @ast.ScalarKind::Bool
    "int32" => @ast.ScalarKind::Int32
    "int64" => @ast.ScalarKind::Int64
    "sint32" => @ast.ScalarKind::Sint32
    "sint64" => @ast.ScalarKind::Sint64
    "sfixed32" => @ast.ScalarKind::Sfixed32
    "sfixed64" => @ast.ScalarKind::Sfixed64
    "uint32" => @ast.ScalarKind::Uint32
    "uint64" => @ast.ScalarKind::Uint64
    "fixed32" => @ast.ScalarKind::Fixed32
    "fixed64" => @ast.ScalarKind::Fixed64
    "float" => @ast.ScalarKind::Float
    "double" => @ast.ScalarKind::Double
    "string" => @ast.ScalarKind::String
    "bytes" => @ast.ScalarKind::Bytes
    _ =>
      match raw.strip_prefix("enum:") {
        Some(en) => @ast.ScalarKind::Enum(en.to_owned())
        None => @ast.ScalarKind::Int64
      }
  }
}

///|
fn parse_field_kind_spec(j : Json) -> @ast.FieldKind {
  match j {
    Object(obj) =>
      match obj.get("kind") {
        Some(String("scalar")) => {
          let sk = match obj.get("scalar") {
            Some(String(s)) => parse_scalar_kind_spec(s)
            _ => @ast.ScalarKind::Int64
          }
          @ast.FieldKind::Scalar(sk)
        }
        Some(String("wrapper")) => {
          let sk = match obj.get("scalar") {
            Some(String(s)) => parse_scalar_kind_spec(s)
            _ => @ast.ScalarKind::Int64
          }
          @ast.FieldKind::Wrapper(sk)
        }
        Some(String("message")) => {
          let mname = match obj.get("name") {
            Some(String(s)) => s
            _ => ""
          }
          @ast.FieldKind::Message(mname)
        }
        Some(String("repeated")) => {
          let el = match obj.get("elem") {
            Some(ej) => parse_field_kind_spec(ej)
            None => @ast.FieldKind::Scalar(@ast.ScalarKind::Int64)
          }
          @ast.FieldKind::Repeated(el)
        }
        Some(String("map")) => {
          let kk = match obj.get("key") {
            Some(String(s)) => parse_scalar_kind_spec(s)
            _ => @ast.ScalarKind::String
          }
          let vk = match obj.get("val") {
            Some(vj) => parse_field_kind_spec(vj)
            None => @ast.FieldKind::Scalar(@ast.ScalarKind::String)
          }
          @ast.FieldKind::Map(kk, vk)
        }
        _ => @ast.FieldKind::Scalar(@ast.ScalarKind::Int64)
      }
    _ => @ast.FieldKind::Scalar(@ast.ScalarKind::Int64)
  }
}

///|
fn parse_field_default(j : Json?) -> @ast.FieldDefault {
  match j {
    None => @ast.FieldDefault::Zero
    Some(dj) =>
      match decode_tagged(dj) {
        Ok(@runtime.Value::Bool(b)) => @ast.FieldDefault::Bool(b)
        Ok(@runtime.Value::Int(i)) => @ast.FieldDefault::Int(i)
        Ok(@runtime.Value::Uint(u)) => @ast.FieldDefault::Uint(u)
        Ok(@runtime.Value::Double(d)) => @ast.FieldDefault::Double(d)
        Ok(@runtime.Value::String(s)) => @ast.FieldDefault::String(s)
        Ok(@runtime.Value::Bytes(b)) => @ast.FieldDefault::Bytes(b)
        _ => @ast.FieldDefault::Zero
      }
  }
}

///|
fn parse_field_schema_json(j : Json, syntax : @ast.MessageSyntax) -> @ast.FieldSchema? {
  match j {
    Object(obj) => {
      let name = match obj.get("name") {
        Some(String(s)) => s
        _ => return None
      }
      let number : Int32 = match obj.get("number") {
        Some(Number(n, ..)) => n.to_int()
        _ => 0
      }
      let kind = match obj.get("kind") {
        Some(kj) => parse_field_kind_spec(kj)
        None => return None
      }
      let presence : @ast.FieldPresence? = match obj.get("presence") {
        Some(String("explicit")) => Some(@ast.FieldPresence::Explicit)
        Some(String("implicit")) => Some(@ast.FieldPresence::Implicit)
        Some(String("collection")) => Some(@ast.FieldPresence::Collection)
        _ => None
      }
      let default_value = parse_field_default(obj.get("default"))
      let oneof_group : String? = match obj.get("oneof_group") {
        Some(String(s)) if !s.is_empty() => Some(s)
        _ => None
      }
      Some(
        @ast.FieldSchema::new(
          name,
          kind,
          syntax~,
          number~,
          presence~,
          default_value~,
          oneof_group~,
        ),
      )
    }
    _ => None
  }
}

///|
#export_name("registerConformanceSchemas")
pub fn register_conformance_schemas(schemas_json : String) -> Unit {
  let parsed = @json.parse(schemas_json) catch { _ => return }
  let mut reg = @ast.SchemaRegistry::new()
  match parsed {
    Object(root) => {
      match root.get("messages") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(mobj) => {
                let mname = match mobj.get("name") {
                  Some(String(s)) => s
                  _ => continue
                }
                let syntax = match mobj.get("syntax") {
                  Some(String("proto2")) => @ast.MessageSyntax::Proto2
                  _ => @ast.MessageSyntax::Proto3
                }
                let fields : Array[@ast.FieldSchema] = []
                match mobj.get("fields") {
                  Some(Array(farr)) =>
                    for fj in farr {
                      match parse_field_schema_json(fj, syntax) {
                        Some(fs) => fields.push(fs)
                        None => ()
                      }
                    }
                  _ => ()
                }
                reg = reg.with_message(@ast.MessageSchema::new(mname, syntax, fields))
              }
              _ => ()
            }
          }
        _ => ()
      }
      match root.get("enums") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(eobj) => {
                let ename = match eobj.get("name") {
                  Some(String(s)) => s
                  _ => continue
                }
                let vals : Array[(String, Int64)] = []
                match eobj.get("values") {
                  Some(Object(vobj)) =>
                    for k, vj in vobj {
                      match vj {
                        Number(n, ..) => vals.push((k, n.to_int64()))
                        _ => ()
                      }
                    }
                  _ => ()
                }
                reg = reg.with_enum(@ast.EnumSchema::new(ename, vals))
              }
              _ => ()
            }
          }
        _ => ()
      }
      match root.get("extensions") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(xobj) => {
                let full_name = match xobj.get("full_name") {
                  Some(String(s)) => s
                  _ => continue
                }
                let extendee = match xobj.get("extendee") {
                  Some(String(s)) => s
                  _ => continue
                }
                match xobj.get("field") {
                  Some(fj) =>
                    match parse_field_schema_json(fj, @ast.MessageSyntax::Proto2) {
                      Some(fs) =>
                        reg = reg.with_extension(
                          @ast.ExtensionSchema::new(full_name, extendee, fs),
                        )
                      None => ()
                    }
                  None => ()
                }
              }
              _ => ()
            }
          }
        _ => ()
      }
    }
    _ => ()
  }
  conformance_registry.val = reg
}

///|
#export_name("runConformanceCase")
pub fn run_conformance_case(req_json : String) -> String {
  let parsed = @json.parse(req_json) catch {
    _ =>
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("stage", Json::string("req")),
          ("error", Json::string("bad req json")),
        ]),
      ).stringify()
  }
  let (
    expr_src,
    disable_check,
    check_only,
    container_str,
    has_func_decl,
    type_decls,
    func_decls,
    bindings,
  ) = match parsed {
    Object(obj) => {
      let e = match obj.get("expr") {
        Some(String(s)) => s
        _ => ""
      }
      let dc = match obj.get("disable_check") {
        Some(True) => true
        _ => false
      }
      let co = match obj.get("check_only") {
        Some(True) => true
        _ => false
      }
      let cont = match obj.get("container") {
        Some(String(s)) => s
        _ => ""
      }
      let hfd = match obj.get("has_func_decl") {
        Some(True) => true
        _ => false
      }
      let tdecls : Array[(String, @checker.RichType)] = []
      match obj.get("type_env") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(tobj) => {
                let tname = match tobj.get("name") {
                  Some(String(s)) => s
                  _ => continue
                }
                let ty = match tobj.get("type_spec") {
                  Some(spec) => decode_rich_type_spec(spec)
                  None => @checker.RichType::Basic(@ast.CelType::Dyn)
                }
                tdecls.push((tname, ty))
              }
              _ => ()
            }
          }
        _ => ()
      }
      let fdecls : Array[(String, Array[@checker.RichType], @checker.RichType, Bool)] = []
      match obj.get("func_decls") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(fobj) => {
                let fname = match fobj.get("name") {
                  Some(String(s)) => s
                  _ => continue
                }
                match fobj.get("overloads") {
                  Some(Array(ovls)) =>
                    for ovl in ovls {
                      match ovl {
                        Object(oobj) => {
                          let params : Array[@checker.RichType] = []
                          match oobj.get("params") {
                            Some(Array(parr)) =>
                              for pj in parr {
                                params.push(decode_rich_type_spec(pj))
                              }
                            _ => ()
                          }
                          let res = match oobj.get("result") {
                            Some(rj) => decode_rich_type_spec(rj)
                            None => @checker.RichType::Basic(@ast.CelType::Dyn)
                          }
                          let is_inst = match oobj.get("is_instance") {
                            Some(True) => true
                            _ => false
                          }
                          fdecls.push((fname, params, res, is_inst))
                        }
                        _ => ()
                      }
                    }
                  _ => ()
                }
              }
              _ => ()
            }
          }
        _ => ()
      }
      let bs : Array[(String, @runtime.Value)] = []
      match obj.get("bindings") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(bobj) => {
                let name = match bobj.get("name") {
                  Some(String(s)) => s
                  _ => continue
                }
                match bobj.get("value") {
                  Some(vj) =>
                    match decode_tagged(vj) {
                      Ok(v) => bs.push((name, v))
                      Err(err) =>
                        return Json::object(
                          Map([
                            ("ok", Json::boolean(false)),
                            ("stage", Json::string("binding")),
                            ("error", Json::string(err)),
                          ]),
                        ).stringify()
                    }
                  None => ()
                }
              }
              _ => ()
            }
          }
        _ => ()
      }
      (e, dc, co, cont, hfd, tdecls, fdecls, bs)
    }
    _ => ("", false, false, "", false, [], [], [])
  }
  let mut act = @cel.activation()
    .with_container(container_str)
    .with_schema_registry(conformance_registry.val)
  let use_strict_type_env = !type_decls.is_empty() || !func_decls.is_empty() || !has_func_decl
  let allow_undecl = has_func_decl && func_decls.is_empty() && type_decls.is_empty()
  ignore(use_strict_type_env)
  let mut env = @cel.type_env(
    allow_undeclared_vars=allow_undecl || (type_decls.is_empty() && func_decls.is_empty()),
    container=container_str,
  ).with_schema_registry(conformance_registry.val)
  for pair in bindings {
    act = act.with_var(pair.0, pair.1)
    if type_decls.is_empty() && func_decls.is_empty() {
      env = env.with_var(pair.0, pair.1.cel_type())
    }
  }
  for tpair in type_decls {
    env = env.with_rich_var(tpair.0, tpair.1)
  }
  for fpair in func_decls {
    env = env.with_rich_function(
      fpair.0,
      fpair.1,
      fpair.2,
      is_instance=fpair.3,
    )
  }
  let ast = match @cel.parse(expr_src) {
    Ok(a) => a
    Err(d) =>
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("stage", Json::string("parse")),
          ("error", Json::string(d.format())),
        ]),
      ).stringify()
  }
  let mut deduced_json : Json = Json::null()
  if !disable_check {
    let (chk, rich_res) = @checker.check_rich(ast, env)
    if !chk.is_ok() {
      let msg = chk.diagnostics.map(fn(d) { d.format() }).join("; ")
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("stage", Json::string("check")),
          ("error", Json::string(msg)),
        ]),
      ).stringify()
    }
    deduced_json = @checker.rich_type_to_json(rich_res)
  }
  if check_only {
    return Json::object(
      Map([
        ("ok", Json::boolean(true)),
        ("val", encode_tagged(@runtime.Value::Null)),
        ("deduced_type", deduced_json),
      ]),
    ).stringify()
  }
  let opt = @cel.optimize_ast(ast)
  match @runtime.eval(opt.expr, act) {
    Ok(rep) =>
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("val", encode_tagged(rep.value)),
          ("deduced_type", deduced_json),
        ]),
      ).stringify()
    Err(e) =>
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("stage", Json::string("eval")),
          ("error", Json::string(e.display())),
        ]),
      ).stringify()
  }
}
'''

NODE_RUNNER = r"""
const fs = require('fs');
const mod = require(process.argv[1]);
const schemasPath = process.argv[2];
if (schemasPath && fs.existsSync(schemasPath)) {
  mod.registerConformanceSchemas(fs.readFileSync(schemasPath, 'utf8'));
}
const cases = JSON.parse(fs.readFileSync(0, 'utf8'));
const out = [];
for (const c of cases) {
  try {
    const raw = mod.runConformanceCase(JSON.stringify({
      expr: c.expr,
      disable_check: !!c.disable_check,
      check_only: !!c.check_only,
      container: c.container || '',
      has_func_decl: !!c.has_func_decl,
      type_env: c.type_env || [],
      func_decls: c.func_decls || [],
      bindings: c.bindings || []
    }));
    const parsed = JSON.parse(raw);
    parsed.id = c.id;
    out.push(parsed);
  } catch (e) {
    out.push({ id: c.id, ok: false, stage: 'panic', error: String(e) });
  }
}
process.stdout.write(JSON.stringify(out));
"""


def resolve_moon_env() -> tuple[str, dict[str, str]]:
    """Locate the `moon` CLI from PATH, MOON_HOME, or ~/.moon/bin."""
    env = os.environ.copy()
    exe_name = "moon.exe" if os.name == "nt" else "moon"
    which_moon = shutil.which(exe_name) or shutil.which("moon")
    if which_moon:
        return which_moon, env

    candidates: list[Path] = []
    if env.get("MOON_HOME"):
        candidates.append(Path(env["MOON_HOME"]))
    candidates.append(Path.home() / ".moon")
    if pwd is not None and hasattr(os, "getuid"):
        try:
            candidates.append(Path(pwd.getpwuid(os.getuid()).pw_dir) / ".moon")
        except (KeyError, OSError):
            pass

    for home in candidates:
        cand = home / "bin" / exe_name
        if cand.is_file() and os.access(cand, os.X_OK):
            env["PATH"] = str(cand.parent) + os.pathsep + env.get("PATH", "")
            env.setdefault("MOON_HOME", str(home))
            return str(cand), env

    raise FileNotFoundError(
        "Could not locate 'moon' executable on PATH, MOON_HOME/bin, or ~/.moon/bin."
    )


def resolve_node() -> str:
    """Locate the `node` CLI from PATH."""
    node_cmd = shutil.which("node.exe" if os.name == "nt" else "node") or shutil.which("node")
    if not node_cmd:
        raise FileNotFoundError("Could not locate 'node' executable on PATH.")
    return node_cmd


def values_equal(
    got: dict,
    exp: dict,
    normalized_type_displays: list[tuple[str, str]] | None = None,
) -> bool:
    """Compare tagged CEL values returned by MoonBit and exported cel-spec expectations."""
    gk, ek = got.get("kind"), exp.get("kind")
    if gk != ek:
        return False
    if gk == "null":
        return True
    if gk == "bool":
        gv = got.get("bool_val")
        # The Go corpus exporter omits its default false bool_val.
        ev = exp.get("bool_val", False)
        return type(gv) is bool and type(ev) is bool and gv is ev
    if gk in ("int", "uint", "string", "bytes", "timestamp", "duration"):
        return got.get("val", "") == exp.get("val", "")
    if gk == "type":
        gv = got.get("val", "")
        ev = exp.get("val", "")
        return gv == ev
    if gk == "double":
        gv, ev = got.get("val", ""), exp.get("val", "")
        if gv == ev:
            return True
        if gv == "NaN" and ev == "NaN":
            return True
        try:
            gd, ed = float(gv), float(ev)
            if math.isnan(gd) and math.isnan(ed):
                return True
            if math.isinf(gd) and math.isinf(ed):
                return (gd > 0) == (ed > 0)
            return gd == ed
        except ValueError:
            return False
    if gk == "list":
        gl, el = got.get("list_val", []), exp.get("list_val", [])
        return len(gl) == len(el) and all(
            values_equal(a, b, normalized_type_displays) for a, b in zip(gl, el)
        )
    if gk == "map":
        gm, em = got.get("map_val", []), exp.get("map_val", [])
        if len(gm) != len(em):
            return False
        used = [False] * len(gm)
        for ee in em:
            matched = False
            for i, ge in enumerate(gm):
                if (
                    not used[i]
                    and values_equal(ge["key"], ee["key"], normalized_type_displays)
                    and values_equal(ge["value"], ee["value"], normalized_type_displays)
                ):
                    used[i] = True
                    matched = True
                    break
            if not matched:
                return False
        return True
    if gk == "object":
        gt = got.get("type_name", "").lstrip(".")
        et = exp.get("type_name", "").lstrip(".")
        if gt != et:
            return False
        gf = got.get("fields", [])
        ef = exp.get("fields", [])
        if len(gf) != len(ef):
            return False
        used = [False] * len(gf)
        for ee in ef:
            matched = False
            for i, ge in enumerate(gf):
                if (
                    not used[i]
                    and values_equal(ge["key"], ee["key"], normalized_type_displays)
                    and values_equal(ge["value"], ee["value"], normalized_type_displays)
                ):
                    used[i] = True
                    matched = True
                    break
            if not matched:
                return False
        return True
    return False


def rich_types_equal(got_dt: object, exp_dt: object) -> bool:
    """Compare @checker.rich_type_to_json output with exported TypeEnvType specs."""
    if not isinstance(exp_dt, dict):
        return False
    ek = exp_dt.get("kind")
    if isinstance(got_dt, str):
        mapping = {
            "dyn": "dyn",
            "null_type": "null",
            "bool": "bool",
            "int": "int",
            "uint": "uint",
            "double": "double",
            "string": "string",
            "bytes": "bytes",
            "google.protobuf.Timestamp": "timestamp",
            "google.protobuf.Duration": "duration",
        }
        if got_dt in mapping:
            return ek == mapping[got_dt]
        if got_dt == "type":
            return ek == "type" and (exp_dt.get("elem") or {"kind": "dyn"}).get("kind") == "dyn"
        return False
    if not isinstance(got_dt, dict):
        return False
    if "list_type" in got_dt:
        return ek == "list" and rich_types_equal(got_dt["list_type"], exp_dt.get("elem", {"kind": "dyn"}))
    if "map_type" in got_dt and isinstance(got_dt["map_type"], dict):
        mt = got_dt["map_type"]
        return (
            ek == "map"
            and rich_types_equal(mt.get("key_type"), exp_dt.get("key", {"kind": "dyn"}))
            and rich_types_equal(mt.get("value_type"), exp_dt.get("val", {"kind": "dyn"}))
        )
    if "type" in got_dt:
        return ek == "type" and rich_types_equal(got_dt["type"], exp_dt.get("elem", {"kind": "dyn"}))
    if "wrapper" in got_dt:
        return ek == "wrapper" and rich_types_equal(got_dt["wrapper"], exp_dt.get("elem", {"kind": "dyn"}))
    if "message_type" in got_dt:
        return ek == "message" and got_dt["message_type"].lstrip(".") == exp_dt.get("name", "").lstrip(".")
    if "type_param" in got_dt:
        return ek == "type_param" and got_dt["type_param"] == exp_dt.get("name")
    if "abstract_type" in got_dt and isinstance(got_dt["abstract_type"], dict):
        at = got_dt["abstract_type"]
        aname = at.get("name")
        aps = at.get("parameter_types", [])
        if aname == "optional_type" and ek == "optional":
            return len(aps) == 1 and rich_types_equal(aps[0], exp_dt.get("elem", {"kind": "dyn"}))
        if ek == "abstract" and aname == exp_dt.get("name"):
            eps = exp_dt.get("params") or []
            return len(aps) == len(eps) and all(rich_types_equal(g, e) for g, e in zip(aps, eps))
    return False


def evaluate_case(
    case: dict,
    got: dict,
    normalized_type_displays: list[tuple[str, str]] | None = None,
) -> tuple[bool, str]:
    """Evaluate a single conformance case outcome against its expectation."""
    ek = case["expect_kind"]
    if ek == "typed_result":
        if not got.get("ok"):
            return False, f"UNEXPECTED_ERR({got.get('stage')}): {got.get('error', '')}"
        exp_type = case.get("expect_type")
        if exp_type is not None:
            got_type = got.get("deduced_type")
            if not rich_types_equal(got_type, exp_type):
                return False, f"TYPE_MISMATCH: got={got_type!r} exp={exp_type!r}"
        exp_val = case.get("expect_val")
        if exp_val is not None:
            local_norms: list[tuple[str, str]] = []
            if not values_equal(got.get("val", {}), exp_val, local_norms):
                return False, f"VALUE_MISMATCH: got={got.get('val')} exp={exp_val}"
            if normalized_type_displays is not None and local_norms:
                normalized_type_displays.extend(local_norms)
        return True, ""
    if ek == "value":
        local_norms: list[tuple[str, str]] = []
        if got.get("ok") and values_equal(got["val"], case["expect_val"], local_norms):
            if normalized_type_displays is not None and local_norms:
                normalized_type_displays.extend(local_norms)
            return True, ""
        if not got.get("ok"):
            return False, f"UNEXPECTED_ERR({got.get('stage')}): {got.get('error', '')}"
        return False, f"VALUE_MISMATCH: got={got.get('val')} exp={case['expect_val']}"
    if ek == "error":
        if not got.get("ok"):
            stage = got.get("stage")
            if stage in VALID_ERROR_STAGES:
                return True, ""
            return False, f"HARNESS_OR_PANIC_ERR({stage}): {got.get('error', '')}"
        return False, f"EXPECTED_ERR_GOT_VAL: got={got.get('val')}"
    if ek == "unknown":
        if got.get("ok") and got.get("val", {}).get("kind") == "unknown":
            return True, ""
        return False, f"EXPECTED_UNKNOWN: got={got}"
    return False, f"UNSUPPORTED_EXPECT_KIND: {ek}"


def load_cases(path: Path) -> tuple[list[dict], str]:
    """Check and decode the same pinned gzip bytes in one read."""
    if not path.is_file():
        raise FileNotFoundError(f"Missing conformance corpus: {path}")
    compressed = path.read_bytes()
    digest = hashlib.sha256(compressed).hexdigest()
    if digest != CORPUS_SHA256:
        raise ValueError(f"Conformance corpus SHA-256 mismatch: expected {CORPUS_SHA256}, got {digest}")
    return json.loads(gzip.decompress(compressed)), digest


def harness_result_error(row: dict, case: dict | None = None) -> str | None:
    """Distinguish broken probe transport from CEL-language errors."""
    ok = row.get("ok")
    if ok is True:
        # The current probe omits stage for a successful evaluation.
        if "stage" in row and row["stage"] != "eval":
            return f"successful row at unexpected stage {row['stage']!r}"
        value = row.get("val")
        if not isinstance(value, dict) or not isinstance(value.get("kind"), str):
            return "successful row missing a tagged value"
        if value["kind"] == "bool" and type(value.get("bool_val")) is not bool:
            return "successful row has a malformed Boolean value"
        if case is not None and case.get("expect_kind") == "typed_result":
            if case.get("expect_type") is not None and "deduced_type" not in row:
                return "typed_result row missing deduced_type"
    elif ok is False:
        stage = row.get("stage")
        if not isinstance(stage, str) or stage not in VALID_ERROR_STAGES:
            return f"non-language rejection at stage {stage!r}: {row.get('error', '')}"
    else:
        return "row missing a Boolean ok flag"
    return None


def matches_divergence_receipt(row: dict, expected: bool) -> bool:
    """An approved divergence must evaluate successfully to its pinned CEL Bool."""
    value = row.get("val")
    return (
        row.get("ok") is True
        and ("stage" not in row or row["stage"] == "eval")
        and isinstance(value, dict)
        and value.get("kind") == "bool"
        and value.get("bool_val") is expected
    )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Run official google/cel-spec conformance tests against XinOrigin/moon_cel."
    )
    parser.add_argument(
        "--min-pass",
        type=int,
        default=CORE_STD_MIN_PASS,
        help=f"Minimum required passes on Core + Standard Extension suites (default: {CORE_STD_MIN_PASS}).",
    )
    parser.add_argument(
        "--failures-out",
        type=Path,
        default=None,
        help="Optional path to write detailed failure JSON (not written by default).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")

    args = parse_args(argv)
    try:
        cases, cases_sha256 = load_cases(CASES_GZ_PATH)
        moon_cmd, env = resolve_moon_env()
        node_cmd = resolve_node()
    except Exception as exc:
        print(f"SETUP ERROR: {exc}", file=sys.stderr)
        return 1

    total_parsed = len(cases)
    skipped_cases = [c for c in cases if c.get("skipped")]
    skip_buckets: Counter[str] = Counter()
    container_skipped_by_suite: Counter[str] = Counter()
    for c in skipped_cases:
        bucket = classify_skip_reason(c.get("skipped", ""))
        skip_buckets[bucket] += 1
        if bucket == "container":
            container_skipped_by_suite[c["suite"]] += 1
    proto_skipped_count = skip_buckets["proto"]
    matcher_skipped_count = skip_buckets["unsupported_matcher"]
    container_skipped_count = skip_buckets["container"]
    runnable = [c for c in cases if not c.get("skipped")]
    for c in runnable:
        c["id"] = f"{c['suite']}/{c['section']}/{c['name']}"

    tmp_dir = REPO_ROOT / TMP_PKG
    atexit.register(lambda: shutil.rmtree(tmp_dir, ignore_errors=True))
    shutil.rmtree(tmp_dir, ignore_errors=True)

    try:
        tmp_dir.mkdir(parents=True, exist_ok=True)
        (tmp_dir / "moon.pkg").write_text(MOON_PKG, encoding="utf-8")
        (tmp_dir / "probe.mbt").write_text(PROBE_MBT, encoding="utf-8")

        build_proc = subprocess.run(
            [moon_cmd, "build", TMP_PKG, "--target", "js", "--release"],
            cwd=str(REPO_ROOT),
            env=env,
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
        )
        if build_proc.returncode != 0:
            print("BUILD FAILED:", file=sys.stderr)
            if build_proc.stdout:
                print(build_proc.stdout, file=sys.stderr)
            if build_proc.stderr:
                print(build_proc.stderr, file=sys.stderr)
            return 1

        js_path = REPO_ROOT / "_build" / "js" / "release" / "build" / TMP_PKG / f"{TMP_PKG}.js"
        node_proc = subprocess.run(
            [node_cmd, "-e", NODE_RUNNER, str(js_path), str(SCHEMAS_JSON_PATH)],
            input=json.dumps(runnable),
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
        )
        if node_proc.returncode != 0:
            print("NODE RUNNER FAILED:", file=sys.stderr)
            if node_proc.stderr:
                print(node_proc.stderr, file=sys.stderr)
            return 1
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)

    try:
        results = json.loads(node_proc.stdout)
    except ValueError as exc:
        print(f"CONFORMANCE HARNESS FAILED: invalid result JSON: {exc}", file=sys.stderr)
        return 1
    if not isinstance(results, list) or len(results) != len(runnable):
        actual_count = len(results) if isinstance(results, list) else type(results).__name__
        print(
            f"CONFORMANCE HARNESS FAILED: result count mismatch: expected {len(runnable)}, got {actual_count}",
            file=sys.stderr,
        )
        return 1
    expected_ids = [c["id"] for c in runnable]
    if any(not isinstance(g, dict) for g in results) or [g.get("id") for g in results] != expected_ids:
        print("CONFORMANCE HARNESS FAILED: result ID sequence mismatch", file=sys.stderr)
        return 1
    harness_failures = [
        (row["id"], err)
        for case, row in zip(runnable, results)
        if (err := harness_result_error(row, case)) is not None
    ]
    if harness_failures:
        print(f"CONFORMANCE HARNESS FAILED: {len(harness_failures)} invalid row(s)", file=sys.stderr)
        for case_id, err in harness_failures[:15]:
            print(f"  - {case_id}: {err}", file=sys.stderr)
        return 1
    known_rows = {row["id"]: row for row in results if row["id"] in KNOWN_DIVERGENCE_IDS}

    core_pass_by_suite: Counter[str] = Counter()
    core_total_by_suite: Counter[str] = Counter()
    core_failures: list[dict] = []
    normalized_type_cases: list[str] = []

    optional_total_by_suite: Counter[str] = Counter()
    optional_undeclared_by_suite: Counter[str] = Counter()
    optional_other_by_suite: Counter[str] = Counter()

    for case, got in zip(runnable, results):
        suite = case["suite"]
        if suite in OPTIONAL_SUITES:
            optional_total_by_suite[suite] += 1
            err_msg = got.get("error", "")
            if not got.get("ok") and (
                "TYPE_UNKNOWN_FUNCTION" in err_msg
                or "undeclared function" in err_msg
                or "unknown method" in err_msg
            ):
                optional_undeclared_by_suite[suite] += 1
            else:
                optional_other_by_suite[suite] += 1
            continue

        core_total_by_suite[suite] += 1
        case_norms: list[tuple[str, str]] = []
        passed, reason = evaluate_case(case, got, case_norms)
        if passed:
            core_pass_by_suite[suite] += 1
            if case_norms:
                normalized_type_cases.append(f"{suite}/{case['section']}/{case['name']}")
        else:
            core_failures.append(
                {
                    "id": f"{suite}/{case['section']}/{case['name']}",
                    "expr": case["expr"],
                    "disable_check": case["disable_check"],
                    "reason": reason,
                }
            )

    core_suites = sorted(core_total_by_suite)
    core_total = sum(core_total_by_suite.values())
    core_pass = sum(core_pass_by_suite.values())
    full_suites = sum(1 for s in core_suites if core_pass_by_suite[s] == core_total_by_suite[s])
    core_pct = (core_pass * 100.0 / core_total) if core_total else 0.0

    optional_total = sum(optional_total_by_suite.values())

    expected_error_total = sum(
        1 for c in runnable if c["suite"] not in OPTIONAL_SUITES and c["expect_kind"] == "error"
    )
    print(f"=== OFFICIAL google/cel-spec CONFORMANCE AUDIT (XinOrigin/moon_cel, corpus_sha256={cases_sha256}) ===")
    print(
        f"Core + Standard Extension Suites ({len(core_suites)} suites): "
        f"{core_pass}/{core_total} ({core_pct:.1f}%) passed "
        f"[incl. {expected_error_total} expected-error stage-verified cases] | "
        f"{full_suites}/{len(core_suites)} suites 100.0% | "
        f"{len(core_failures)} failed"
    )
    print("\nCore + Standard Extension breakdown:")
    for s in core_suites:
        p, t = core_pass_by_suite[s], core_total_by_suite[s]
        note = ""
        if container_skipped_by_suite[s]:
            n = container_skipped_by_suite[s]
            note = f"  [{n}/{t + n} container-namespace cases skipped]"
        print(f"  {s:16s} {p:4d}/{t:<4d} ({p * 100.0 / t:5.1f}%){note}")

    if optional_total_by_suite:
        print("\nOptional / Unimplemented Extension Suites (Not Counted as Passes):")
        for s in sorted(optional_total_by_suite):
            t = optional_total_by_suite[s]
            undecl = optional_undeclared_by_suite[s]
            other = optional_other_by_suite[s]
            desc = "K8s net.IP/net.CIDR" if s == "network_ext" else "Compiled-plan cel.block/cel.index/cel.iterVar"
            print(
                f"  {s:16s}  0/{t:<4d} — Not Implemented "
                f"({desc}; {undecl} undeclared-function errors"
                + (f", {other} parse/other" if other else "")
                + ")"
            )

    if core_failures:
        print(f"\nCore + Standard Extension divergences ({len(core_failures)}):")
        for fail in core_failures:
            print(f"  - {fail['id']}: {fail['expr']}")
            print(f"    {fail['reason']}")

    non_empty_suites = len(core_suites) + len(optional_total_by_suite)
    skip_parts = [f"{proto_skipped_count} protobuf message/Any/type_env"]
    if matcher_skipped_count:
        skip_parts.append(f"{matcher_skipped_count} type_deductions result_matcher")
    if container_skipped_count:
        container_suite_summary = ", ".join(
            f"{s}: {container_skipped_by_suite[s]}" for s in sorted(container_skipped_by_suite)
        )
        skip_parts.append(f"{container_skipped_count} non-proto container [{container_suite_summary}]")
    print("\nCorpus accounting (google/cel-spec tests/simple/testdata):")
    print(
        f"  Upstream .textproto files  : {UPSTREAM_TEXTPROTO_FILES} total "
        f"({PARSED_TEXTPROTO_FILES} parsed -> {non_empty_suites} non-empty suites + "
        f"{EMPTY_STUB_TEXTPROTO_FILES} empty upstream stub [unknowns.textproto: 0 cases], "
        f"{EXCLUDED_DESCRIPTOR_FILES} excluded files)"
    )
    print(
        f"  Parsed cases ({PARSED_TEXTPROTO_FILES:2d} files)     : {total_parsed} total "
        f"({len(runnable)} runnable + {len(skipped_cases)} skipped: "
        + " + ".join(skip_parts)
        + ")"
    )
    print(
        f"  Runnable suite split       : {core_total} Core + Standard + block_ext + type_deductions ({len(core_suites)} suites) "
        f"+ {optional_total} Optional/Unimplemented ({len(optional_total_by_suite)} suite(s): {', '.join(sorted(optional_total_by_suite))})"
    )
    print(
        f"  Type-display normalizations: {len(normalized_type_cases)} passing cases "
        f"(list<*>/map<*> -> list/map in values_equal)"
    )
    if normalized_type_cases:
        print(f"    Cases: {', '.join(normalized_type_cases)}")

    if args.failures_out is not None:
        args.failures_out.write_text(
            json.dumps(core_failures, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        print(f"\nWrote {len(core_failures)} Core + Std failure details to {args.failures_out}")

    if core_pass < args.min_pass:
        print(
            f"\nREGRESSION GATE FAILED: Core + Standard Extension passes {core_pass} < minimum {args.min_pass}",
            file=sys.stderr,
        )
        return 1

    if args.min_pass == CORE_STD_MIN_PASS and not KNOWN_DIVERGENCE_IDS.issubset(
        {c["id"] for c in runnable}
    ):
        print("\nREGRESSION GATE FAILED: Missing expected divergence IDs in corpus.", file=sys.stderr)
        return 1

    failure_ids = {f["id"] for f in core_failures}
    unexpected = sorted(failure_ids - KNOWN_DIVERGENCE_IDS)
    if unexpected:
        print(
            "\nREGRESSION GATE FAILED: unexpected failing IDs outside the registered "
            "divergences (a new failure may not be offset by a higher total):",
            file=sys.stderr,
        )
        for cid in unexpected:
            print(f"  - {cid}", file=sys.stderr)
        return 1
    xpass = sorted(KNOWN_DIVERGENCE_IDS - failure_ids)
    if xpass:
        print(
            "\nREGRESSION GATE FAILED: registered divergence(s) now pass (XPASS). "
            "Review them, raise CORE_STD_MIN_PASS and delete them from "
            "KNOWN_DIVERGENCE_IDS:",
            file=sys.stderr,
        )
        for cid in xpass:
            print(f"  - {cid}", file=sys.stderr)
        return 1
    receipt_mismatches = [
        (case_id, expected)
        for case_id, expected in KNOWN_DIVERGENCE_BOOLS.items()
        if not matches_divergence_receipt(known_rows.get(case_id, {}), expected)
    ]
    if receipt_mismatches:
        print("\nREGRESSION GATE FAILED: registered divergence outcome changed:", file=sys.stderr)
        for case_id, expected in receipt_mismatches:
            print(
                f"  - {case_id}: expected successful eval Bool({str(expected).lower()}), "
                f"got {known_rows.get(case_id)!r}",
                file=sys.stderr,
            )
        return 1
    print(
        f"\nREGRESSION GATE PASSED: {core_pass}/{core_total} >= {args.min_pass}; "
        f"failing IDs and outcomes match the {len(KNOWN_DIVERGENCE_IDS)} registered divergences"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
