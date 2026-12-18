// Runs ready-for-agent issues through the Dfirmed fully automated mode, one at a
// time per machine. Nix prepends `MACHINES`, `QUEUES`, `RUNTIME_MODE`, `MODEL` and `T3_BIN`.
import { execFile } from "node:child_process";

const { workflow, step, agent, title, subject, tags, skip, stop, every, issues, runs, start, Tick, Issue } = T3;

const LABEL = "ready-for-agent";
const HOST_LABEL = "host:"; // `host:<machine>` pins an issue to that machine
const BUSY = new Set(["running", "waiting", "paused"]);

const Result = Schema.Struct({
  outcome: Schema.Literals(["pr", "stopped"]),
  url: Schema.optional(Schema.String),
  summary: Schema.String,
});

// Pure: which machine each issue goes to, oldest issue first.
// `free` is in preference order; each machine takes at most one issue.
function assign(candidates, free) {
  const left = [...free];
  const out = [];
  for (const c of [...candidates].sort((a, b) => (a.issue.createdAt < b.issue.createdAt ? -1 : 1))) {
    const pinned = c.issue.labels.map((l) => l.name).find((n) => n.startsWith(HOST_LABEL));
    const allowed = pinned ? [pinned.slice(HOST_LABEL.length)] : c.machines;
    const at = left.findIndex((m) => allowed.includes(m));
    if (at === -1) continue; // its machines are busy; a later issue may still fit elsewhere
    out.push({ ...c, machine: left[at] });
    left.splice(at, 1);
  }
  return out;
}

const environmentOf = (name) => MACHINES.find((m) => m.name === name)?.environment ?? null;

const issueRun = workflow(
  "issue-run",
  {
    version: 1,
    payload: Schema.Struct({ issue: Issue, project: Schema.String, machine: Schema.String }),
    // Hand the freed machine to the next issue now, not at the next tick.
    onEnd: (_payload, end) => start(issueQueue, { scheduledAt: new Date().toISOString() }, { key: `after/${end.id}` }),
  },
  Effect.fn(function* ({ issue, project, machine }) {
    yield* tags([`machine:${machine}`]);
    yield* title(`${issue.displayKey} ${issue.title} (${machine})`);
    yield* subject(issue);
    const environment = environmentOf(machine);
    const run = yield* agent.try("run", {
      project,
      ...(environment ? { environment } : { issue }),
      title: `${issue.displayKey} ${issue.title}`,
      runtimeMode: RUNTIME_MODE,
      model: MODEL,
      timeout: "8 hours",
      // Long: the step prompts an idle thread even while its subagents still run.
      quiet: "3 hours",
      returns: Result,
      brief: [
        `Run issue ${issue.url} in the fully automated mode, following this repository's AGENTS.md workflow.`,
        "Nobody is watching this thread while you work. Humans merge: never merge or enable auto-merge.",
        "While you wait on subagents or background commands, end your turn without submitting a result.",
        "When the run ends, call t3_submit_output once:",
        '- outcome "pr" with the draft PR URL in `url`, when the package stage opened it;',
        '- outcome "stopped" when the workflow says to stop and wait for a human: put the one question, your recommendation and what "no" means in `summary`.',
        "`summary` is the runner's final message.",
      ].join("\n"),
    });
    if (run.outcome === "failed") {
      // Never started (machine went offline): the queue hands it to the next machine.
      if (!run.thread) yield* tags([`machine:${machine}`, "unstarted"]);
      return yield* stop(`${run.thread ? "agent failed" : `could not start on ${machine}`}: ${run.reason}`);
    }
    return run.value;
  }),
);

const reachable = () =>
  Effect.tryPromise(
    () =>
      new Promise((resolve, reject) =>
        execFile(T3_BIN, ["environment", "list", "--json"], (error, out) => (error ? reject(error) : resolve(out))),
      ),
  ).pipe(
    Effect.map((out) => {
      const listed = out.trim().startsWith("[") ? JSON.parse(out) : [];
      return listed.filter((e) => e.status === "reachable").map((e) => e.environmentId);
    }),
  );

const issueQueue = workflow(
  "issue-queue",
  { version: 1, payload: Tick, triggers: [every("2 minutes")], concurrency: 1 },
  Effect.fn(function* () {
    const failed = [];
    const candidates = [];
    for (const [i, queue] of QUEUES.entries()) {
      const listed = yield* step.try(
        `list-${i}`,
        { returns: Schema.Array(Issue) },
        issues.list({ project: queue.project, labels: [LABEL], limit: 100 }),
      );
      if (listed.outcome === "failed") failed.push(`${queue.project}: ${listed.reason}`);
      else
        for (const issue of listed.value)
          // The Dfirmed runner assigns itself at pickup, so an assigned issue is taken.
          if (issue.assignees.length === 0) candidates.push({ issue, project: queue.project, machines: queue.machines });
    }

    const started = yield* step.try(
      "assign",
      { returns: Schema.Array(Schema.String) },
      Effect.gen(function* () {
        const online = yield* reachable();
        const all = yield* runs({ workflow: issueRun, limit: 500 });
        const busy = new Set(all.filter((r) => BUSY.has(r.status)).flatMap((r) => r.tags));
        const free = MACHINES.filter(
          (m) => !busy.has(`machine:${m.name}`) && (m.environment === null || online.includes(m.environment)),
        ).map((m) => m.name);
        // An issue runs once; again only if every earlier attempt never started.
        const fresh = candidates.flatMap((c) => {
          const prior = all.filter((r) => r.key.startsWith(`issue/${c.issue.url}/`));
          return prior.every((r) => r.tags.includes("unstarted")) ? [{ ...c, attempt: prior.length }] : [];
        });
        const out = [];
        for (const a of assign(fresh, free)) {
          yield* start(issueRun, { issue: a.issue, project: a.project, machine: a.machine }, {
            key: `issue/${a.issue.url}/${a.attempt}`,
            subject: a.issue,
          });
          out.push(`${a.issue.displayKey} → ${a.machine}`);
        }
        return out;
      }),
    );
    if (started.outcome === "failed") failed.push(`assign: ${started.reason}`);
    if (failed.length > 0) return yield* stop(`${failed.join("; ")}`);
    if (started.value.length === 0) return yield* skip("nothing to start");
    return started.value;
  }),
);
