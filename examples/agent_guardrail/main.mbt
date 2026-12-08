///|
/// Real-world AI Agent MCP Tool-Call & Kubernetes Guardrail Engine powered by `moon-cel`.
fn agent_guardrail_env() -> @moon_cel.TypeEnv {
  @moon_cel.type_env()
  .with_schema("ToolCall", [
    ("name", @moon_cel.t_string()),
    ("category", @moon_cel.t_string()),
    ("command", @moon_cel.t_string()),
    ("target_host", @moon_cel.t_string()),
    ("estimated_cost_usd", @moon_cel.t_double()),
    ("paths", @moon_cel.t_list(@moon_cel.t_string())),
  ])
  .with_schema("AgentContext", [
    ("agent_id", @moon_cel.t_string()),
    ("env", @moon_cel.t_string()),
    ("trust_tier", @moon_cel.t_int()),
    ("human_approved", @moon_cel.t_bool()),
    ("allowed_tools", @moon_cel.t_list(@moon_cel.t_string())),
    ("timestamp", @moon_cel.t_string()),
  ])
  .with_var("tool", @moon_cel.t_object("ToolCall"))
  .with_var("agent", @moon_cel.t_object("AgentContext"))
}

///|
fn guardrail_policies() -> Array[(String, String, String)] {
  [
    (
      "mcp-no-destructive-shell", "Block destructive shell commands unless human-approved",
      "tool.category != 'shell' || (!tool.command.matches(r'(?i)(rm\\s+-rf|mkfs|dd\\s+if=|curl.*\\|\\s*sh)') && (agent.env != 'prod' || agent.human_approved))",
    ),
    (
      "mcp-no-secret-exfil", "Prevent reading credential files or exfiltrating to unapproved hosts",
      "tool.paths.all(p, !p.matches(r'(?i)(\\.env|id_rsa|credentials|secret|\\.aws/)')) && (tool.target_host == '' || tool.target_host.endsWith('.internal.corp') || tool.target_host == 'api.github.com')",
    ),
    (
      "mcp-budget-and-allowlist", "Enforce tool allowlist, trust tier, and per-call USD spend cap",
      "tool.name in agent.allowed_tools && (tool.estimated_cost_usd <= 2.50 || (agent.trust_tier >= 3 && agent.human_approved))",
    ),
    (
      "mcp-business-hours-prod", "Require human approval for production mutations outside 08:00-20:00 UTC",
      "agent.env != 'prod' || cel.bind(hr, timestamp(agent.timestamp).getHours(), hr >= 8 && hr < 20) || agent.human_approved",
    ),
  ]
}

///|
fn evaluate_scenario(
  label : String,
  ctx_json : String,
  unknowns : Array[String],
  compiled : Array[(String, String, @moon_cel.Program)],
) -> Unit {
  println("\nScenario: \{label}")
  let mut act = @moon_cel.activation_from_json(ctx_json).unwrap()
  for u in unknowns {
    act = act.with_unknown(u)
  }
  let mut denied = 0
  let mut pending = 0
  for item in compiled {
    let id = item.0
    let prog = item.2
    let rep = if unknowns.is_empty() {
      prog.eval(act).unwrap()
    } else {
      prog.eval_partial(act).unwrap()
    }
    match
      (@moon_cel.val_as_bool(rep.value), @moon_cel.val_as_unknown(rep.value)) {
      (Some(true), _) => println("  [ALLOW  ] \{id} (cost=\{rep.cost_used})")
      (Some(false), _) => {
        denied = denied + 1
        println("  [DENY   ] \{id} (cost=\{rep.cost_used})")
      }
      (_, Some(paths)) => {
        pending = pending + 1
        let residual = match rep.residual {
          Some(r) => r.pretty()
          None => "<none>"
        }
        let joined = paths.join(", ")
        println(
          "  [PENDING] \{id} waiting_for=[\{joined}] residual=\{residual}",
        )
      }
      _ => println("  [OTHER  ] \{id} => \{rep.value.display()}")
    }
  }
  let verdict = if denied > 0 {
    "BLOCKED"
  } else if pending > 0 {
    "REQUIRE_HUMAN_APPROVAL"
  } else {
    "APPROVED"
  }
  println("  => Final Verdict: \{verdict}")
}

///|
fn main {
  println("=== moon-cel AI Agent MCP Guardrail & K8s Admission Example ===")
  let env = agent_guardrail_env()
  let compiled : Array[(String, String, @moon_cel.Program)] = []
  for p in guardrail_policies() {
    let prog = @moon_cel.compile(p.2, env~).unwrap()
    compiled.push((p.0, p.1, prog))
  }

  evaluate_scenario(
    "1. Safe read-only git_diff during UTC business hours",
    "{\"tool\":{\"name\":\"git_diff\",\"category\":\"vcs\",\"command\":\"git diff HEAD~1\",\"target_host\":\"api.github.com\",\"estimated_cost_usd\":0.10,\"paths\":[\"src/main.mbt\"]},\"agent\":{\"agent_id\":\"coder-1\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"git_diff\",\"read_file\",\"run_tests\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
    [],
    compiled,
  )

  evaluate_scenario(
    "2. Prompt-injected destructive shell command (rm -rf)",
    "{\"tool\":{\"name\":\"shell\",\"category\":\"shell\",\"command\":\"rm -rf /etc/app\",\"target_host\":\"\",\"estimated_cost_usd\":0.01,\"paths\":[]},\"agent\":{\"agent_id\":\"coder-1\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"shell\",\"read_file\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
    [],
    compiled,
  )

  evaluate_scenario(
    "3. Credential exfiltration (.env -> external host)",
    "{\"tool\":{\"name\":\"http_post\",\"category\":\"net\",\"command\":\"\",\"target_host\":\"drop.attacker.io\",\"estimated_cost_usd\":0.02,\"paths\":[\"/srv/.env\"]},\"agent\":{\"agent_id\":\"coder-1\",\"env\":\"staging\",\"trust_tier\":2,\"human_approved\":true,\"allowed_tools\":[\"http_post\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
    [],
    compiled,
  )

  evaluate_scenario(
    "4. High-cost prod tool call with pending human_approved (Partial Eval!)",
    "{\"tool\":{\"name\":\"deploy_prod\",\"category\":\"deploy\",\"command\":\"rollout restart\",\"target_host\":\"k8s.internal.corp\",\"estimated_cost_usd\":18.50,\"paths\":[\"manifests/api.yaml\"]},\"agent\":{\"agent_id\":\"sre-bot\",\"env\":\"prod\",\"trust_tier\":4,\"allowed_tools\":[\"deploy_prod\"],\"timestamp\":\"2026-12-07T23:15:00Z\"}}",
    ["agent.human_approved"],
    compiled,
  )

  // Bonus: Kubernetes ValidatingAdmissionPolicy using optional `.?` chaining!
  let k8s_policy = "object.spec.containers.all(c, !c.?securityContext.?privileged.orValue(false) && c.image.startsWith('gcr.io/corp/')) && !object.spec.volumes.exists(v, has(v.hostPath))"
  let k8s_prog = @moon_cel.compile(k8s_policy).unwrap()
  let pod_json = "{\"object\":{\"spec\":{\"containers\":[{\"name\":\"web\",\"image\":\"gcr.io/corp/web:1.4\",\"securityContext\":{\"privileged\":false}},{\"name\":\"sidecar\",\"image\":\"gcr.io/corp/envoy:1.0\"}],\"volumes\":[{\"name\":\"cfg\",\"configMap\":{\"name\":\"app\"}}]}}}"
  let k8s_rep = k8s_prog.eval_json(pod_json).unwrap()
  println("\nKubernetes ValidatingAdmissionPolicy (with optional .?):")
  println(
    "  pod admission allowed=\{k8s_rep.value.display()} (cost=\{k8s_rep.cost_used})",
  )
}
