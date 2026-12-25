import { useCallback, useEffect, useRef, useState } from "react";
import { Pause, Play, RefreshCw, ShieldCheck, Trash2 } from "lucide-react";
import { Button, Card, Chip, Empty, Spinner } from "@/components/ui";
import { request } from "@/domain/registry";

type LogEntry = {
  id: number;
  at: string;
  origin: string;
  kind: string;
  sql: string;
  duration_ms: number;
  rows: number | null;
  ok: boolean;
};
type LogResponse = { entries: LogEntry[]; capacity: number };
type TableStat = { name: string; rows: number; size_bytes: number };
type IndexStat = { table_name: string; name: string; scans: number; size_bytes: number };
type Stats = {
  tables: TableStat[];
  indexes: IndexStat[];
  database_bytes: number;
  version: string;
};
type Plan = {
  title: string;
  sql: string;
  plan: string[];
  planning_ms: number | null;
  execution_ms: number | null;
};
type LabStep = { title: string; sql: string; result: string; kind: "ok" | "error" | "rollback" };
type Lab = { available: boolean; steps: LabStep[]; message: string };

const KINDS = ["all", "SELECT", "INSERT", "UPDATE", "DELETE", "CALL", "SET"] as const;
const ORIGINS = [
  { id: "api", label: "Requests from this app" },
  { id: "background", label: "Background jobs" },
  { id: "all", label: "Everything" },
] as const;

const kindTone = (kind: string) =>
  kind === "SELECT" ? "blue" : kind === "CALL" ? "green" : kind === "SET" ? "neutral" : "amber";

function bytes(value: number) {
  if (value < 1024) return `${value} B`;
  if (value < 1024 ** 2) return `${(value / 1024).toFixed(0)} kB`;
  if (value < 1024 ** 3) return `${(value / 1024 ** 2).toFixed(1)} MB`;
  return `${(value / 1024 ** 3).toFixed(2)} GB`;
}

const clock = (iso: string) =>
  new Date(iso).toLocaleTimeString("en-GB", {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    timeZone: "Asia/Karachi",
  });

export function SqlLog() {
  const [origin, setOrigin] = useState<(typeof ORIGINS)[number]["id"]>("api");
  const [kind, setKind] = useState<(typeof KINDS)[number]>("all");
  const [live, setLive] = useState(true);
  const [data, setData] = useState<LogResponse | null>(null);
  const [error, setError] = useState("");
  const [open, setOpen] = useState<number | null>(null);
  const controller = useRef<AbortController | null>(null);

  const load = useCallback(() => {
    controller.current?.abort();
    const next = new AbortController();
    controller.current = next;
    request<LogResponse>(
      `/database-reports/query-log?origin=${origin}&kind=${kind}&limit=100`,
      "GET",
      undefined,
      next.signal,
    )
      .then((response) => {
        if (next.signal.aborted) return;
        setData(response);
        setError("");
      })
      .catch((reason: Error) => {
        if (!next.signal.aborted) setError(reason.message);
      });
  }, [origin, kind]);

  useEffect(() => {
    load();
    if (!live) return () => controller.current?.abort();
    const timer = window.setInterval(load, 3000);
    return () => {
      window.clearInterval(timer);
      controller.current?.abort();
    };
  }, [load, live]);

  const clear = () =>
    request("/database-reports/query-log/clear", "POST", {})
      .then(load)
      .catch((reason: Error) => setError(reason.message));

  const entries = data?.entries ?? [];
  const slowest = entries.reduce((max, item) => Math.max(max, item.duration_ms), 0);

  return (
    <Card
      title="Live SQL log"
      subtitle="Every statement the application sends to PostgreSQL, newest first"
      action={
        <Chip tone={live ? "green" : "neutral"} dot>
          {live ? "Live" : "Paused"}
        </Chip>
      }
    >
      <div className="sql-log-toolbar">
        <div className="sql-log-chips" role="group" aria-label="Statement type">
          {KINDS.map((item) => (
            <button
              key={item}
              className={item === kind ? "selected" : ""}
              onClick={() => setKind(item)}
            >
              {item === "all" ? "All" : item}
            </button>
          ))}
        </div>
        <select
          aria-label="Where the statements came from"
          value={origin}
          onChange={(event) => setOrigin(event.target.value as typeof origin)}
        >
          {ORIGINS.map((item) => (
            <option key={item.id} value={item.id}>
              {item.label}
            </option>
          ))}
        </select>
        <Button onClick={() => setLive((value) => !value)}>
          {live ? <Pause size={15} /> : <Play size={15} />} {live ? "Pause" : "Resume"}
        </Button>
        <Button onClick={load}>
          <RefreshCw size={15} /> Refresh
        </Button>
        <Button onClick={clear}>
          <Trash2 size={15} /> Clear
        </Button>
      </div>
      <p className="sql-log-note">
        <ShieldCheck size={14} /> Statement text only. Values sent with a query are never stored,
        and long text literals are shortened. Kept in memory (last {data?.capacity ?? 300}).
      </p>
      {error && <p role="alert">{error}</p>}
      {!data && !error && (
        <p role="status">
          <Spinner /> Loading the SQL log…
        </p>
      )}
      {data && !entries.length && (
        <Empty
          title="Nothing logged yet"
          text="Open another tab or run a report. The SQL behind each action appears here."
        />
      )}
      {entries.length > 0 && (
        <ol className="sql-log-list">
          {entries.map((entry) => (
            <li key={entry.id} className={entry.ok ? "" : "failed"}>
              <button
                aria-expanded={open === entry.id}
                onClick={() => setOpen(open === entry.id ? null : entry.id)}
              >
                <span className="sql-log-meta">
                  <time>{clock(entry.at)}</time>
                  <Chip tone={kindTone(entry.kind)}>{entry.kind}</Chip>
                  {!entry.ok && <Chip tone="amber">failed</Chip>}
                  <span className="sql-log-origin">{entry.origin}</span>
                  <span className="sql-log-numbers">
                    {entry.rows != null && entry.rows >= 0 ? `${entry.rows} rows · ` : ""}
                    <b
                      className={
                        entry.duration_ms > 0 && entry.duration_ms === slowest ? "slow" : ""
                      }
                    >
                      {entry.duration_ms.toFixed(2)} ms
                    </b>
                  </span>
                </span>
                <code className={open === entry.id ? "expanded" : ""}>{entry.sql}</code>
              </button>
            </li>
          ))}
        </ol>
      )}
    </Card>
  );
}

export function Performance({ reports }: { reports: { id: string; title: string }[] }) {
  const [stats, setStats] = useState<Stats | null>(null);
  const [error, setError] = useState("");
  const [report, setReport] = useState(reports[0]?.id ?? "");
  const [plan, setPlan] = useState<Plan | null>(null);
  const [planning, setPlanning] = useState(false);
  const [planError, setPlanError] = useState("");

  useEffect(() => {
    const controller = new AbortController();
    request<Stats>("/database-reports/stats", "GET", undefined, controller.signal)
      .then((data) => !controller.signal.aborted && setStats(data))
      .catch((reason: Error) => !controller.signal.aborted && setError(reason.message));
    return () => controller.abort();
  }, []);

  const explain = () => {
    if (!report) return;
    setPlanning(true);
    setPlan(null);
    setPlanError("");
    request<Plan>(`/database-reports/${encodeURIComponent(report)}/explain`)
      .then(setPlan)
      .catch((reason: Error) => setPlanError(reason.message))
      .finally(() => setPlanning(false));
  };

  const biggest = Math.max(1, ...(stats?.tables.map((table) => table.rows) ?? [1]));
  const usedIndexes = stats?.indexes.filter((index) => index.scans > 0).length ?? 0;

  return (
    <>
      <Card
        title="Database size and usage"
        subtitle="Live counts from PostgreSQL"
        action={stats ? <Chip>{bytes(stats.database_bytes)}</Chip> : undefined}
      >
        {error && <p role="alert">{error}</p>}
        {!stats && !error && (
          <p role="status">
            <Spinner /> Counting rows…
          </p>
        )}
        {stats && (
          <>
            <p className="sql-log-note">{stats.version.split(",")[0]}</p>
            <div className="database-report-table">
              <table>
                <thead>
                  <tr>
                    <th>Table</th>
                    <th>Rows</th>
                    <th aria-label="Relative size" />
                    <th>Total size</th>
                  </tr>
                </thead>
                <tbody>
                  {stats.tables.map((table) => (
                    <tr key={table.name}>
                      <td>
                        <code>{table.name}</code>
                      </td>
                      <td>{table.rows.toLocaleString()}</td>
                      <td className="stat-bar-cell">
                        <span
                          className="stat-bar"
                          style={{ width: `${Math.max(2, (table.rows / biggest) * 100)}%` }}
                        />
                      </td>
                      <td>{bytes(table.size_bytes)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </Card>
      {stats && (
        <Card
          title="Index usage"
          subtitle="How often PostgreSQL has chosen each index since statistics were last reset"
          action={
            <Chip>
              {usedIndexes} of {stats.indexes.length} used
            </Chip>
          }
        >
          <div className="database-report-table">
            <table>
              <thead>
                <tr>
                  <th>Index</th>
                  <th>Table</th>
                  <th>Scans</th>
                  <th>Size</th>
                </tr>
              </thead>
              <tbody>
                {stats.indexes.map((index) => (
                  <tr key={index.name}>
                    <td>
                      <code>{index.name}</code>
                    </td>
                    <td>{index.table_name}</td>
                    <td>{index.scans.toLocaleString()}</td>
                    <td>{bytes(index.size_bytes)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}
      <Card
        title="Query plan analyzer"
        subtitle="EXPLAIN (ANALYZE, BUFFERS) runs the report in a read-only transaction"
      >
        <div className="sql-log-toolbar">
          <select
            aria-label="Report to analyze"
            value={report}
            onChange={(event) => setReport(event.target.value)}
          >
            {reports.map((item) => (
              <option key={item.id} value={item.id}>
                {item.title}
              </option>
            ))}
          </select>
          <Button disabled={planning || !report} onClick={explain}>
            Analyze plan
          </Button>
        </div>
        {planning && (
          <p role="status">
            <Spinner /> Running EXPLAIN ANALYZE…
          </p>
        )}
        {planError && <p role="alert">{planError}</p>}
        {plan && (
          <>
            <div className="plan-summary">
              <span>
                Planning <b>{plan.planning_ms?.toFixed(2) ?? "—"} ms</b>
              </span>
              <span>
                Execution <b>{plan.execution_ms?.toFixed(2) ?? "—"} ms</b>
              </span>
              <span>
                Scans <b>{plan.plan.filter((line) => /Scan/.test(line)).length}</b>
              </span>
              <span>
                Sequential <b>{plan.plan.filter((line) => /Seq Scan/.test(line)).length}</b>
              </span>
            </div>
            <pre className="plan-text">
              {plan.plan.map((line, index) => (
                <span
                  key={index}
                  className={/Seq Scan/.test(line) ? "seq" : /Index|Bitmap/.test(line) ? "idx" : ""}
                >
                  {line + "\n"}
                </span>
              ))}
            </pre>
            <p className="sql-log-note">
              Green lines use an index, amber lines read the whole table. Small tables often use a
              sequential scan on purpose because it is cheaper.
            </p>
          </>
        )}
      </Card>
    </>
  );
}

export function TransactionLab() {
  const [lab, setLab] = useState<Lab | null>(null);
  const [running, setRunning] = useState(false);
  const [error, setError] = useState("");

  const run = () => {
    setRunning(true);
    setError("");
    request<Lab>("/database-reports/transaction-lab", "POST", {})
      .then(setLab)
      .catch((reason: Error) => setError(reason.message))
      .finally(() => setRunning(false));
  };

  return (
    <Card
      title="Transaction lab"
      subtitle="Atomicity demonstrated with the real field registration procedure"
      action={
        <Chip tone="blue">
          <ShieldCheck size={12} /> Always rolled back
        </Chip>
      }
    >
      <p>
        Registering a field writes two rows: the field and its first crop season. The lab calls the
        real <code>register_field_with_season</code> procedure twice. The first run succeeds and is
        then cancelled with <code>ROLLBACK</code>. The second run fails halfway and shows that the
        first insert disappears too. No farm data is changed.
      </p>
      <div className="database-query-actions lab-actions">
        <Button variant="primary" disabled={running} onClick={run}>
          {running ? <Spinner /> : <Play size={15} />} Run the demonstration
        </Button>
      </div>
      {error && <p role="alert">{error}</p>}
      {lab && !lab.available && <Empty title="Not ready" text={lab.message} />}
      {lab?.available && (
        <>
          <ol className="lab-steps">
            {lab.steps.map((step) => (
              <li key={step.title} className={step.kind}>
                <strong>{step.title}</strong>
                <code>{step.sql}</code>
                <span>{step.result}</span>
              </li>
            ))}
          </ol>
          <p className="sql-log-note">
            <ShieldCheck size={14} /> {lab.message}
          </p>
        </>
      )}
    </Card>
  );
}
