PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS services (
    name TEXT PRIMARY KEY,
    path TEXT NOT NULL,
    language TEXT DEFAULT 'unknown',
    role TEXT DEFAULT 'service',
    default_branch TEXT DEFAULT 'main',
    has_codegraph INTEGER DEFAULT 0,
    last_scanned_at TEXT DEFAULT ''
);

CREATE TABLE IF NOT EXISTS endpoints (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    service TEXT NOT NULL,
    protocol TEXT NOT NULL,
    identifier TEXT NOT NULL,
    method TEXT DEFAULT '',
    file_path TEXT DEFAULT '',
    line_num INTEGER DEFAULT 0,
    FOREIGN KEY (service) REFERENCES services(name) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS edges (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source_service TEXT NOT NULL,
    target_service TEXT NOT NULL,
    relation_type TEXT NOT NULL,
    detail TEXT NOT NULL,
    source_file TEXT DEFAULT '',
    confidence TEXT DEFAULT 'medium',
    origin TEXT DEFAULT 'auto',
    UNIQUE(source_service, target_service, relation_type, detail)
);

CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_endpoints_service ON endpoints(service);
CREATE INDEX IF NOT EXISTS idx_endpoints_proto_id ON endpoints(protocol, identifier);
CREATE INDEX IF NOT EXISTS idx_edges_source ON edges(source_service);
CREATE INDEX IF NOT EXISTS idx_edges_target ON edges(target_service);
