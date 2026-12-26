import { useEffect, useState } from "react";
import { Database, RefreshCw } from "lucide-react";
import { Button, Card, Chip, Empty, PageTitle, Spinner } from "@/components/ui";
import { request } from "@/domain/registry";
import { Performance, SqlLog, TransactionLab } from "./DatabaseTools";

type Report = { id: string; title: string; concepts: string };
type ReportResult = {
  title: string;
  concepts: string;
  sql: string;
  columns: string[];
  rows: Record<string, string | number | boolean | null>[];
  truncated: boolean;
};
type Column = { table_name: string; column_name: string; data_type: string; is_nullable: string };
type Definition = {
  name: string;
  definition: string;
  table_name?: string;
  kind?: string;
  function_definition?: string;
};
type Schema = {
  columns: Column[];
  constraints: (Definition & { table_name: string; kind: string })[];
  indexes: Definition[];
  views: Definition[];
  routines: Definition[];
  triggers: Definition[];
};
type Section = "queries" | "schema" | "objects" | "log" | "performance" | "transactions";
const SCHEMA_SECTIONS: Section[] = ["schema", "objects"];

function QueryResult({ result }: { result: ReportResult }) {
  return (
    <Card
      title={result.title}
      subtitle={result.concepts}
      action={<Chip>{result.rows.length} rows</Chip>}
    >
      {result.rows.length ? (
        <div className="database-report-table">
          <table>
            <thead>
              <tr>
                {result.columns.map((column) => (
                  <th key={column}>{column.replace(/_/g, " ")}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {result.rows.map((row, index) => (
                <tr key={index}>
                  {result.columns.map((column) => (
                    <td key={column}>{row[column] === null ? "—" : String(row[column])}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <Empty
          title="No matching records"
          text="This query found no records in the current database."
        />
      )}
      {result.truncated && <p>Showing the first 500 rows.</p>}
      <details className="database-report-sql" open>
        <summary>View SQL</summary>
        <pre>{result.sql}</pre>
      </details>
    </Card>
  );
}

function SchemaDesign({ schema }: { schema: Schema }) {
  const tables = [...new Set(schema.columns.map((column) => column.table_name))];
  const [table, setTable] = useState(tables[0] ?? "");
  const constraints = schema.constraints.filter((constraint) => constraint.table_name === table);
  return (
    <>
      <Card
        title="Core ER model"
        subtitle="Entity relationships and cardinalities"
        action={<Chip>{tables.length} entities</Chip>}
      >
        <div className="database-er-model">
          <div>
            <code>farmers</code>
            <span>1 → N</span>
            <code>fields</code>
            <span>1 → N</span>
            <code>crop_seasons</code>
            <span>1 → N</span>
            <code>irrigation_decisions</code>
          </div>
          <div>
            <code>farmers</code>
            <span>1 → 0..1</span>
            <code>assistant_identities</code>
            <span>1 → N</span>
            <code>assistant_messages</code>
          </div>
          <div>
            <code>fields</code>
            <span>1 → 0..1</span>
            <code>irrigation_settings</code>
          </div>
        </div>
      </Card>
      <Card
        title="Relational schema"
        subtitle="Live PostgreSQL catalog • column types, keys and constraints"
      >
        <div className="database-entity-list">
          {tables.map((name) => (
            <button
              className={name === table ? "selected" : ""}
              key={name}
              onClick={() => setTable(name)}
            >
              <Database size={15} /> {name}
            </button>
          ))}
        </div>
        <h3 className="database-subheading">{table}</h3>
        <div className="database-report-table">
          <table>
            <thead>
              <tr>
                <th>Column</th>
                <th>Data type</th>
                <th>Nullable</th>
              </tr>
            </thead>
            <tbody>
              {schema.columns
                .filter((column) => column.table_name === table)
                .map((column) => (
                  <tr key={column.column_name}>
                    <td>{column.column_name}</td>
                    <td>{column.data_type}</td>
                    <td>{column.is_nullable}</td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
        <h3 className="database-subheading">Keys & constraints</h3>
        {constraints.map((constraint) => (
          <div className="database-constraint" key={constraint.name}>
            <Chip tone={constraint.kind === "p" ? "green" : "neutral"}>
              {(
                { p: "PK", f: "FK", u: "UNIQUE", c: "CHECK", n: "NOT NULL" } as Record<
                  string,
                  string
                >
              )[constraint.kind] ?? constraint.kind}
            </Chip>
            <code>{constraint.definition}</code>
          </div>
        ))}
      </Card>
      <Card title="ER relationships" subtitle="Foreign key relationships enforced by the database">
        <div className="database-relationship-list">
          {schema.constraints
            .filter((constraint) => constraint.kind === "f")
            .map((constraint) => (
              <div key={constraint.name}>
                <strong>{constraint.table_name}</strong>
                <span>→</span>
                <code>{constraint.definition}</code>
              </div>
            ))}
        </div>
      </Card>
      <Card title="EER design & normalization">
        <div className="database-concept-grid">
          <div>
            <h3>1NF</h3>
            <p>
              Registry attributes have scalar values. Structured JSON documents retain grouped
              settings and evidence.
            </p>
          </div>
          <div>
            <h3>2NF</h3>
            <p>
              Irrigation decisions depend on the complete compound key of season, date and revision.
            </p>
          </div>
          <div>
            <h3>3NF / BCNF</h3>
            <p>
              Farmer, field and crop season records are decomposed to prevent repetition and update
              anomalies. Controlled derived and owner attributes have documented exceptions.
            </p>
          </div>
        </div>
        <div className="database-eer">
          <strong>Conceptual water supply specialization</strong>
          <div>
            <span>Water supply</span>
            <span>↓</span>
            <span className="database-eer-subtypes">
              <span>Canal supply</span>
              <span>Tubewell supply</span>
            </span>
          </div>
          <p>
            Overlapping optional subtypes. The operational settings store both typed configurations
            in JSONB.
          </p>
        </div>
      </Card>
    </>
  );
}

function Objects({ schema }: { schema: Schema }) {
  const groups = [
    { title: "SQL views", objects: schema.views },
    { title: "Stored procedures & functions", objects: schema.routines },
    { title: "Database triggers", objects: schema.triggers },
    { title: "Database indexes", objects: schema.indexes },
  ];
  return (
    <>
      {groups.map((group) => (
        <Card key={group.title} title={group.title} action={<Chip>{group.objects.length}</Chip>}>
          {group.objects.map((object) => (
            <details className="database-object" key={object.name}>
              <summary>
                <strong>{object.name}</strong>
                <span>{object.kind ?? object.table_name}</span>
              </summary>
              <pre>{object.definition}</pre>
              {object.function_definition && <pre>{object.function_definition}</pre>}
            </details>
          ))}
        </Card>
      ))}
      <Card title="Transaction handling & optimization">
        <div className="database-concept-grid">
          <div>
            <h3>Atomic registration</h3>
            <p>
              Farmer creation, field insertion and initial crop season are committed together. A
              failure rolls back the transaction.
            </p>
          </div>
          <div>
            <h3>Revision checks</h3>
            <p>
              Irrigation decisions preserve approved revisions and use a field lock to detect
              conflicting updates.
            </p>
          </div>
          <div>
            <h3>Query plans</h3>
            <p>
              PostgreSQL uses indexes such as fields_farmer_idx and the PostGIS geometry index.
              EXPLAIN ANALYZE compares sequential and indexed scans in the coursework SQL script.
            </p>
          </div>
        </div>
      </Card>
    </>
  );
}

export default function DatabaseReports() {
  const [reports, setReports] = useState<Report[]>([]);
  const [selected, setSelected] = useState("");
  const [result, setResult] = useState<ReportResult | null>(null);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [version, setVersion] = useState(0);
  const [section, setSection] = useState<Section>("queries");
  const [schema, setSchema] = useState<Schema | null>(null);
  const [schemaError, setSchemaError] = useState("");

  useEffect(() => {
    const controller = new AbortController();
    request<Report[]>("/database-reports", "GET", undefined, controller.signal)
      .then((items) => {
        if (controller.signal.aborted) return;
        setReports(items);
        setSelected(items[0]?.id ?? "");
        if (!items.length) setLoading(false);
      })
      .catch((reason: Error) => {
        if (controller.signal.aborted) return;
        setError(reason.message);
        setLoading(false);
      });
    return () => controller.abort();
  }, []);

  useEffect(() => {
    if (!selected) return;
    const controller = new AbortController();
    setLoading(true);
    setResult(null);
    setError("");
    request<ReportResult>(
      `/database-reports/${encodeURIComponent(selected)}`,
      "GET",
      undefined,
      controller.signal,
    )
      .then((data) => {
        if (!controller.signal.aborted) setResult(data);
      })
      .catch((reason: Error) => {
        if (!controller.signal.aborted) setError(reason.message);
      })
      .finally(() => {
        if (!controller.signal.aborted) setLoading(false);
      });
    return () => controller.abort();
  }, [selected, version]);

  useEffect(() => {
    if (!SCHEMA_SECTIONS.includes(section) || schema) return;
    const controller = new AbortController();
    setSchemaError("");
    request<Schema>("/database-reports/schema", "GET", undefined, controller.signal)
      .then((data) => {
        if (!controller.signal.aborted) setSchema(data);
      })
      .catch((reason: Error) => {
        if (!controller.signal.aborted) setSchemaError(reason.message);
      });
    return () => controller.abort();
  }, [section, schema]);

  return (
    <>
      <PageTitle
        eyebrow="RELATIONAL DATABASE"
        title="Database Reports"
        description="Explore real SQL queries, relational design, constraints, procedural SQL, query plans and live database activity."
      />
      <div className="database-section-tabs" aria-label="Database systems features">
        {(
          [
            {
              id: "queries",
              title: "SQL Reports",
              note: `${reports.length || "—"} query examples`,
            },
            { id: "schema", title: "Schema & ER Design", note: "Entities, keys, relationships" },
            { id: "objects", title: "Views, Triggers & Routines", note: "Stored SQL and indexes" },
            { id: "log", title: "Live SQL Log", note: "Queries the app ran" },
            { id: "performance", title: "Performance", note: "Row counts, indexes, EXPLAIN" },
            { id: "transactions", title: "Transaction Lab", note: "Commit and rollback demo" },
          ] as const
        ).map((tab) => (
          <button
            key={tab.id}
            className={section === tab.id ? "selected" : ""}
            onClick={() => setSection(tab.id)}
          >
            <strong>{tab.title}</strong>
            <small>{tab.note}</small>
          </button>
        ))}
      </div>
      {section === "queries" ? (
        <div className="database-query-layout">
          <Card title="Query catalog" subtitle="Select a report to execute its SQL">
            <div className="filters database-query-select">
              <select
                aria-label="Database report"
                value={selected}
                onChange={(event) => setSelected(event.target.value)}
                disabled={!reports.length}
              >
                {!reports.length && <option value="">No reports available</option>}
                {reports.map((report) => (
                  <option key={report.id} value={report.id}>
                    {report.title}
                  </option>
                ))}
              </select>
            </div>
            <div className="database-query-buttons">
              {reports.map((report) => (
                <button
                  key={report.id}
                  className={report.id === selected ? "selected" : ""}
                  onClick={() => setSelected(report.id)}
                >
                  <strong>{report.title}</strong>
                  <small>{report.concepts}</small>
                </button>
              ))}
            </div>
          </Card>
          <div className="database-query-result">
            <div className="database-query-actions">
              <Button
                disabled={loading || !selected}
                onClick={() => setVersion((value) => value + 1)}
              >
                <RefreshCw size={16} /> Refresh
              </Button>
            </div>
            {loading && (
              <Card>
                <p role="status">
                  <Spinner /> Running database report…
                </p>
              </Card>
            )}
            {error && (
              <Card>
                <p role="alert">{error}</p>
              </Card>
            )}
            {result && <QueryResult result={result} />}
          </div>
        </div>
      ) : section === "log" ? (
        <SqlLog />
      ) : section === "performance" ? (
        <Performance reports={reports} />
      ) : section === "transactions" ? (
        <TransactionLab />
      ) : schema ? (
        section === "schema" ? (
          <SchemaDesign schema={schema} />
        ) : (
          <Objects schema={schema} />
        )
      ) : (
        <Card>
          {schemaError ? (
            <p role="alert">{schemaError}</p>
          ) : (
            <p role="status">
              <Spinner /> Reading PostgreSQL schema…
            </p>
          )}
        </Card>
      )}
    </>
  );
}
