// Runs ready-for-agent issues through the Dfirmed fully automated mode, one at a
// time per machine. Nix prepends `MACHINES`, `QUEUES`, `RUNTIME_MODE`, `MODEL` and `T3_BIN`.
import { execFile } from "node:child_process";

const { workflow, step, agent, title, subject, tags, skip, stop, every, issues, runs, start, Tick, Issue } = T3;

const LABEL = "ready-for-agent";
const NEEDS_YOU = "needs-you";
const HOST_LABEL = "host:"; // `host:<machine>` pins an issue to that machine
const OPEN_LIMIT = 500;
const BUSY = new Set(["running", "waiting", "paused"]);

const Prepared = Schema.Struct({
  outcome: Schema.Literals(["ready", "refused"]),
  worktree: Schema.optional(Schema.String),
  summary: Schema.String,
});

const Result = Schema.Struct({
  outcome: Schema.Literals(["pr", "stopped"]),
  url: Schema.optional(Schema.String),
  summary: Schema.String,
});

// Pure: the issues under "## Blocked by" in the triage comment, unless it says None.
// "#N" and ".../issues/N" are this repo's issues; "owner/repo#N" is another repo's.
function blockersOf(comments) {
  const comment = comments.find((c) => c.body.includes("## Blocked by"));
  if (!comment) return [];
  const section = comment.body.split("## Blocked by")[1].split(/\n## /)[0].trim();
  if (section.startsWith("None")) return [];
  const refs = [];
  for (const m of section.matchAll(/([\w.-]+\/[\w.-]+)?#(\d+)|\/issues\/(\d+)/g))
    refs.push(m[1] ? `${m[1]}#${m[2]}` : `#${m[2] ?? m[3]}`);
  return [...new Set(refs)];
}

// Pure: why pre-flight would refuse the issue now, or null. Skipped issues stay
// queued and are checked again each tick. `openKeys` is null when the open
// issues are unknown; a blocker then counts as open, as does another repo's.
function refusal(issue, detail, openKeys) {
  const labels = issue.labels.map((l) => l.name);
  if (labels.includes("needs-info")) return "needs-info";
  if (labels.includes("ready-for-human") && labels.includes("ui")) return "ready-for-human + ui";
  if (detail.linkedPullRequests.some((pr) => pr.state === "open")) return "has an open PR";
  const open = blockersOf(detail.comments).filter((k) => openKeys === null || !k.startsWith("#") || openKeys.includes(k));
  return open.length > 0 ? `blocked by ${open.join(" ")}` : null;
}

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

// Version 2 stays until its runs end: T3 replays a live run against its own version.
// Version 3 keeps each agent step in the folder it is given.
const issueRunVersion = (version, workspace) =>
  workflow(
  "issue-run",
  {
    version,
    payload: Schema.Struct({ issue: Issue, project: Schema.String, machine: Schema.String }),
    asks: { [NEEDS_YOU]: "Issue run needs you" },
    // Hand the freed machine to the next issue now, not at the next tick.
    onEnd: (_payload, end) => start(issueQueue, { scheduledAt: new Date().toISOString() }, { key: `after/${end.id}` }),
  },
  Effect.fn(function* ({ issue, project, machine }) {
    yield* tags([`machine:${machine}`]);
    yield* title(`${issue.displayKey} ${issue.title} (${machine})`);
    yield* subject(issue);
    const environment = environmentOf(machine);
    const where = environment ? { environment } : { issue };
    const failed = (r) =>
      Effect.gen(function* () {
        // Never started (machine went offline): the queue hands it to the next machine.
        if (!r.thread) yield* tags([`machine:${machine}`, "unstarted"]);
        return yield* stop(`${r.thread ? "agent failed" : `could not start on ${machine}`}: ${r.reason}`);
      });

    // A short thread makes the issue's worktree, so the runner's thread sits in it:
    // T3 then shows its diff and links its PR, and the branch keeps the workflow's name.
    const prep = yield* agent.try("prepare", {
      project,
      ...where,
      title: `${issue.displayKey} pre-flight`,
      // A machine whose new threads default to a new worktree would otherwise
      // give each step its own copy, away from the issue's worktree.
      ...workspace,
      runtimeMode: RUNTIME_MODE,
      model: MODEL,
      timeout: "1 hour",
      returns: Prepared,
      brief: [
        `Prepare issue ${issue.url} for a fully automated run under this repository's AGENTS.md workflow.`,
        "Run only the pre-flight and worktree steps: pre-flight, assigning yourself, and creating the issue's worktree with the workflow's worktree script. Start no stage after that.",
        "When pre-flight refuses the issue, change nothing on GitHub: no comment, label or assignment.",
        "Then call t3_submit_output once:",
        '- outcome "ready" with the worktree\'s absolute path in `worktree`;',
        '- outcome "refused" with what pre-flight reported in `summary`.',
      ].join("\n"),
    });
    if (prep.outcome === "failed") return yield* failed(prep);
    if (prep.value.outcome === "refused" || !prep.value.worktree) {
      // Tried again only once the issue changes.
      yield* tags([`machine:${machine}`, `refused:${issue.updatedAt}`]);
      return yield* stop(`pre-flight refused: ${prep.value.summary}`);
    }

    let run = yield* agent.try("run", {
      project: prep.value.worktree,
      ...where,
      title: `${issue.displayKey} ${issue.title}`,
      ...workspace,
      runtimeMode: RUNTIME_MODE,
      model: MODEL,
      timeout: "8 hours",
      // Long: the step prompts an idle thread even while its subagents still run.
      quiet: "3 hours",
      returns: Result,
      brief: [
        `Run issue ${issue.url} in the fully automated mode, following this repository's AGENTS.md workflow.`,
        "Pre-flight has run and this folder is the issue's worktree: continue from there.",
        "Nobody is watching this thread while you work. Humans merge: never merge or enable auto-merge.",
        "While you wait on subagents or background commands, end your turn without submitting a result.",
        "When the run ends, call t3_submit_output once:",
        '- outcome "pr" with the draft PR URL in `url`, when the package stage opened it;',
        '- outcome "stopped" when the workflow says to stop and wait for a human: put the one question, your recommendation and what "no" means in `summary`.',
        "`summary` is the runner's final message.",
      ].join("\n"),
    });

    // A stop holds the machine: the run waits for your answer, so the queue
    // starts nothing else there meanwhile.
    for (let round = 1; run.outcome === "done" && run.value.outcome === "stopped"; round++) {
      const answer = yield* ask(`answer-${round}`, {
        kind: NEEDS_YOU,
        title: `${issue.displayKey} (${machine}): ${run.value.summary}`.slice(0, 500),
        choices: ["continue", "release"],
        data: { issue: issue.url, machine, question: run.value.summary },
      });
      if (Option.isNone(answer) || answer.value.choice === "release")
        return yield* stop(`released by you: ${run.value.summary}`);
      run = yield* agent.try(`continue-${round}`, {
        thread: run.thread,
        timeout: "8 hours",
        quiet: "3 hours",
        returns: Result,
        brief: [
          "The human answered your question:",
          answer.value.reason ?? "(no text: read their latest reply in this thread)",
          "Continue the run from where it stopped, and submit the result as before.",
        ].join("\n"),
      });
    }
    if (run.outcome === "failed") return yield* failed(run);
    return run.value;
  }),
);
const issueRunV2 = issueRunVersion(2, {});
const issueRun = issueRunVersion(3, { workspace: { type: "root" } });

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
    const openKeys = {};
    for (const [i, queue] of QUEUES.entries()) {
      const listed = yield* step.try(
        `list-${i}`,
        { returns: Schema.Array(Issue) },
        issues.list({ project: queue.project, labels: [LABEL], limit: 100 }),
      );
      const open = yield* step.try(
        `open-${i}`,
        { returns: Schema.Array(Issue) },
        issues.list({ project: queue.project, limit: OPEN_LIMIT }),
      );
      // A failed or full list may miss an open blocker, so blockers then count as open.
      openKeys[queue.project] =
        open.outcome === "done" && open.value.length < OPEN_LIMIT ? open.value.map((o) => o.displayKey) : null;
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
        const all = yield* runs({ workflow: "issue-run", limit: 500 }) // by name: every version;
        const busy = new Set(all.filter((r) => BUSY.has(r.status)).flatMap((r) => r.tags));
        const free = MACHINES.filter(
          (m) => !busy.has(`machine:${m.name}`) && (m.environment === null || online.includes(m.environment)),
        ).map((m) => m.name);
        if (free.length === 0) return [];
        // An issue runs once; again only if every earlier attempt never started,
        // or pre-flight refused it and the issue has changed since.
        const retryable = (r, issue) =>
          r.tags.includes("unstarted") || r.tags.some((t) => t.startsWith("refused:") && t !== `refused:${issue.updatedAt}`);
        const fresh = [];
        const oldestFirst = [...candidates].sort((a, b) => (a.issue.createdAt < b.issue.createdAt ? -1 : 1));
        for (const c of oldestFirst) {
          if (fresh.length >= free.length * 3) break; // enough to fill the free machines
          const prior = all.filter((r) => r.key.startsWith(`issue/${c.issue.url}/`));
          if (!prior.every((r) => retryable(r, c.issue))) continue;
          const detail = yield* issues.read(c.issue);
          if (refusal(c.issue, detail, openKeys[c.project]) !== null) continue;
          fresh.push({ ...c, attempt: prior.length });
        }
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
