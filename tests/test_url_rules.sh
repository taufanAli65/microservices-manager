#!/usr/bin/env bash
# Suite 5: url_rules resolution, gateway routes, ignore globs, scoped graph scans, external nodes

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="URL Rules & Gateway Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

WS="$TEST_TMP_BASE/workspaces/ap"
for pair in gw/internal-gateway biller/biller-service loyalty/loyalty-service pay/payment-service usr/user-service web/main-admin-web tp/starter-lib misc/old-backup; do
    mkdir -p "$WS/${pair%/*}"
    create_git_repo_with_origin "$WS/${pair%/*}" "${pair#*/}" "main"
done

R="$WS/gw/internal-gateway/src/main/resources"
mkdir -p "$R"
cat > "$R/application-sit.properties" <<'EOF'
spring.cloud.gateway.server.webflux.routes[0].id=biller-service
spring.cloud.gateway.server.webflux.routes[0].uri=https://biller-sit-api.example.com
spring.cloud.gateway.server.webflux.routes[0].predicates[0]=Path=/biller-service/**
EOF
cat > "$R/application.yml" <<'EOF'
spring:
  cloud:
    gateway:
      routes:
        - id: loyalty
          uri: https://loyalty-sit-api.example.com
          predicates:
            - Path=/loyalty-service/**
EOF

P="$WS/pay/payment-service/src/main/resources"
mkdir -p "$P"
cat > "$P/application-sit.properties" <<'EOF'
service.user.url=https://user-sit-api.example.com
report.url=https://reporting-sit-api.example.com
target.url=${TARGET_HOST}
maps.url=https://www.google.com/maps
EOF
echo 'dependencies { implementation("com.example:starter-lib:1.0.0") }' > "$WS/pay/payment-service/build.gradle.kts"
echo 'rootProject.name = "starter-lib"' > "$WS/tp/starter-lib/settings.gradle.kts"
echo 'plugins { java }' > "$WS/tp/starter-lib/build.gradle.kts"

E="$WS/web/main-admin-web/src/environments"
mkdir -p "$E"
echo "export const environment = { apiUrl: 'https://internal-sit.example.com/biller-service' };" > "$E/environment.sit.ts"
echo 'const u = "https://user-sit-api.example.com";' > "$WS/misc/old-backup/legacy.ts"

for pair in usr/user-service:users biller/biller-service:status loyalty/loyalty-service:status loyalty/loyalty-service:points; do
    d="$WS/${pair%%:*}/src/main/java"; mkdir -p "$d"
    printf '@RestController class C%s { @GetMapping("/api/v1/%s/{id}") void g() {} }\n' "${pair#*:}" "${pair#*:}" >> "$d/Api.java"
done
A="$WS/web/main-admin-web/src/app"
mkdir -p "$A"
cat > "$A/user.service.ts" <<'EOF'
this.http.get('/api/v1/users/' + id);
this.http.get('/api/v1/usersettings');
this.http.get("/api/v1/status/1");
EOF
echo "this.http.get('/api/v1/points/1');" > "$A/user.service.spec.ts"

(cd "$WS" && "$MARS_BIN" init -y --name AP >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" config set ignore '["*-backup"]' >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" config set url_rules '{"internal_domain":"example.com","host_aliases":{"internal*.example.com":"internal-gateway"},"host_patterns":[{"match":"^(?<x>[a-z0-9-]+?)-(?:(?:dev|sit|uat)-)?api(?:-(?:dev|sit|uat))?\\.example\\.com$","repo":"{x}-service"}]}' >/dev/null 2>&1)

out=$(cd "$WS" && "$MARS_BIN" graph init 2>&1)
assert_exit_zero $? "graph init with url_rules exits 0"
DB="$MARS_HOME/graphs/AP.db"
edge() { sqlite3 "$DB" "SELECT COUNT(*) FROM edges WHERE source_service='$1' AND target_service='$2' AND relation_type='$3';"; }

assert_eq "1" "$(edge internal-gateway biller-service gateway_route)" "properties gateway route -> biller-service"
assert_eq "1" "$(edge internal-gateway loyalty-service gateway_route)" "YAML gateway route -> loyalty-service"
assert_eq "1" "$(edge payment-service user-service http_call)" "env host pattern resolves user-sit-api -> user-service"
assert_eq "1" "$(edge main-admin-web internal-gateway http_call)" "gateway alias wins over path prefix for Angular env URL"
assert_eq "0" "$(edge main-admin-web biller-service http_call)" "no direct web -> biller edge from aliased gateway URL"
assert_eq "1" "$(edge payment-service external:reporting-sit-api.example.com http_call)" "unmatched internal host becomes external node"
assert_eq "0" "$(sqlite3 "$DB" "SELECT COUNT(*) FROM edges WHERE target_service LIKE '%google%' OR target_service LIKE '%TARGET%';")" "placeholders and non-internal hosts dropped"
assert_eq "1" "$(sqlite3 "$DB" "SELECT COUNT(*) FROM edges WHERE source_service='payment-service' AND target_service='starter-lib' AND relation_type='package_dep';")" "Gradle consumer -> Gradle-owned package edge"
assert_eq "1" "$(edge main-admin-web user-service http_call)" "client route literal in single quotes -> owning service"
assert_eq "0" "$(sqlite3 "$DB" "SELECT COUNT(*) FROM edges WHERE source_service='main-admin-web' AND detail LIKE '%usersettings%';")" "route match needs a boundary (no /users -> /usersettings)"
assert_eq "00" "$(edge main-admin-web biller-service http_call)$(edge main-admin-web loyalty-service http_call)" "ambiguous route and spec-file calls create no edge"
assert_eq "ignored" "$(sqlite3 "$DB" "SELECT role FROM services WHERE name='old-backup';")" "ignored repo kept with role=ignored"
assert_eq "0" "$(sqlite3 "$DB" "SELECT COUNT(*) FROM edges WHERE source_service='old-backup';")" "ignored repo is not scanned"

out=$(cd "$WS" && "$MARS_BIN" graph status 2>&1)
assert_contains "$out" "reporting-sit-api.example.com" "status lists unresolved host"
assert_not_contains "$out" "external:reporting" "status hides external nodes from service list"

# Scoped rescan keeps other repos' edges
echo "maps.url=https://www.google.com" > "$P/application-sit.properties"
out=$(cd "$WS" && "$MARS_BIN" graph sync --domain pay 2>&1)
assert_exit_zero $? "scoped graph sync exits 0"
assert_eq "0" "$(edge payment-service user-service http_call)" "scoped rescan refreshes in-scope edges"
assert_eq "1" "$(edge internal-gateway biller-service gateway_route)" "scoped rescan keeps out-of-scope edges"

out=$(cd "$WS" && "$MARS_BIN" graph init --codegraph 2>&1)
assert_exit_nonzero $? "--codegraph without scope is refused"

# Tiered agent context + stack-aware conventions + line cap
CONV="$TEST_TMP_BASE/conventions"
mkdir -p "$CONV/java" "$CONV/spring-boot" "$CONV/angular" "$CONV/process" "$CONV/security"
echo "# index" > "$CONV/README.md"
(cd "$WS" && "$MARS_BIN" config convention "$CONV" >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" config set stack_conventions '{"gradle":["java","spring-boot"],"angular":["typescript","angular"]}' >/dev/null 2>&1)
ctx_root=$("$MARS_BIN" agent context --dir "$WS" 2>&1)
assert_contains "$ctx_root" "Domains (8 repos)" "root tier lists domains instead of every repo"
ctx_dom=$("$MARS_BIN" agent context --dir "$WS/gw" 2>&1)
assert_contains "$ctx_dom" "Active Domain: gw" "domain folder gives domain tier"
assert_contains "$ctx_dom" "internal-gateway --[gateway_route" "domain tier shows cross-domain edges"
ctx_repo=$("$MARS_BIN" agent context --dir "$WS/pay/payment-service" 2>&1)
assert_contains "$ctx_repo" "Stack: gradle" "repo tier shows stack"
assert_contains "$ctx_repo" "$CONV/spring-boot/" "repo tier points to stack convention folder"
assert_not_contains "$ctx_repo" "$CONV/angular/" "repo tier omits other stacks' folders"
ctx_capped=$(MARS_CONTEXT_MAX_LINES=8 "$MARS_BIN" agent context --dir "$WS/pay/payment-service" 2>&1)
assert_eq "8" "$(printf '%s\n' "$ctx_capped" | wc -l | tr -d ' ')" "context is capped at MARS_CONTEXT_MAX_LINES"
assert_contains "$ctx_capped" "[/MARS_CONTEXT]" "capped context keeps closing marker"

HOOK="$TEST_TMP_BASE/session_start.sh"
sed "s|__MARS_ENTRYPOINT__|$MARS_BIN|g" "$TEST_ROOT_DIR/templates/agent/antigravity/session_start.sh" > "$HOOK"
hook_out=$(printf '{"workspacePaths":["%s","%s"]}' "$WS/gw" "$WS/pay/payment-service" | PATH="/usr/bin:/bin:/opt/homebrew/bin" bash "$HOOK")
assert_contains "$hook_out" "Active Domain: gw" "SessionStart handles first workspace path"
assert_contains "$hook_out" "payment-service" "SessionStart handles second workspace path"

finish_suite
