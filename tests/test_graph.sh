#!/usr/bin/env bash
# Suite 2: Fully Local Cross-Service Knowledge Graph (Polyglot Zero-Infra Scanners, Impact CTE, Overrides, Export)

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="Knowledge Graph Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

WS="$TEST_TMP_BASE/workspaces/fintech"
mkdir -p "$WS"

# Create 5 polyglot services + 1 convention repo (NO docker-compose / K8s infra files!)
create_git_repo_with_origin "$WS" "api-gateway" "main"
create_git_repo_with_origin "$WS" "payment-service" "master"
create_git_repo_with_origin "$WS" "ledger-service" "main"
create_git_repo_with_origin "$WS" "notification-service" "main"
create_git_repo_with_origin "$WS" "common-sdk" "main"
create_git_repo_with_origin "$WS" "apollo-convention" "main"

# 1. common-sdk (Node/TS internal package)
cat > "$WS/common-sdk/package.json" <<'EOF'
{
  "name": "@fintech/common-sdk",
  "version": "1.0.0"
}
EOF
touch "$WS/common-sdk/tsconfig.json"

# 2. api-gateway (Node/TS) -> calls payment-service via HTTP route & env URL, uses @fintech/common-sdk
cat > "$WS/api-gateway/package.json" <<'EOF'
{
  "name": "api-gateway",
  "dependencies": {
    "@fintech/common-sdk": "^1.0.0"
  }
}
EOF
touch "$WS/api-gateway/tsconfig.json"
mkdir -p "$WS/api-gateway/src"
cat > "$WS/api-gateway/.env.example" <<'EOF'
PAYMENT_SERVICE_URL=http://payment-service:8081
EOF
cat > "$WS/api-gateway/src/checkout.ts" <<'EOF'
import axios from "axios";
export async function chargeOrder(payload: any) {
  return axios.post(`${process.env.PAYMENT_SERVICE_URL}/api/v1/payments/charge`, payload);
}
EOF

# 3. payment-service (Go) -> exposes HTTP /api/v1/payments/charge, calls ledger-service via gRPC LedgerServiceClient, publishes event payment.settled
cat > "$WS/payment-service/go.mod" <<'EOF'
module github.com/fintech/payment-service

go 1.22
EOF
cat > "$WS/payment-service/main.go" <<'EOF'
package main

func registerRoutes() {
    r.POST("/api/v1/payments/charge", handleCharge)
}

func handleCharge() {
    client := pb.NewLedgerServiceClient(conn)
    client.RecordEntry(ctx, req)
    broker.Publish("payment.settled", payload)
}
EOF

# 4. ledger-service (Go + Protobuf) -> defines gRPC service LedgerService
cat > "$WS/ledger-service/go.mod" <<'EOF'
module github.com/fintech/ledger-service

go 1.22
EOF
mkdir -p "$WS/ledger-service/proto"
cat > "$WS/ledger-service/proto/ledger.proto" <<'EOF'
syntax = "proto3";
package ledger;

service LedgerService {
  rpc RecordEntry (EntryRequest) returns (EntryResponse);
}
EOF

# 5. notification-service (Java/Spring) -> consumes event payment.settled
cat > "$WS/notification-service/pom.xml" <<'EOF'
<project>
  <artifactId>notification-service</artifactId>
</project>
EOF
mkdir -p "$WS/notification-service/src"
cat > "$WS/notification-service/src/PaymentListener.java" <<'EOF'
public class PaymentListener {
    @KafkaListener(topics = "payment.settled")
    public void onPaymentSettled(String msg) {}
}
EOF

# Register workspace with MARS
(cd "$WS" && "$MARS_BIN" init -y --name Fintech >/dev/null 2>&1)

# Build local cross-service graph (--no-codegraph so test stays fast & deterministic)
out=$(cd "$WS" && "$MARS_BIN" graph init --no-codegraph 2>&1)
assert_exit_zero $? "mars graph init --no-codegraph exits 0"
assert_file_exists "$MARS_HOME/graphs/fintech.db" "SQLite graph DB created at MARS_HOME/graphs/fintech.db"

# Verify HTTP detection (api-gateway -> payment-service)
deps_gw=$(cd "$WS" && "$MARS_BIN" graph deps api-gateway --json 2>&1)
assert_contains "$deps_gw" '"service": "payment-service"' "HTTP call edge api-gateway -> payment-service detected"
assert_contains "$deps_gw" '/api/v1/payments/charge' "HTTP route /api/v1/payments/charge matched"
assert_contains "$deps_gw" '"service": "common-sdk"' "Package dep edge api-gateway -> common-sdk detected"

# Verify gRPC + Event detection on payment-service
deps_pay=$(cd "$WS" && "$MARS_BIN" graph deps payment-service --json 2>&1)
assert_contains "$deps_pay" '"service": "ledger-service"' "gRPC edge payment-service -> ledger-service detected"
assert_contains "$deps_pay" 'grpc:LedgerService' "gRPC LedgerService detail recorded"
assert_contains "$deps_pay" '"service": "notification-service"' "Event flow edge payment-service -> notification-service detected"
assert_contains "$deps_pay" 'topic:payment.settled' "Event topic payment.settled matched"

# Verify multi-hop transitive impact analysis!
# If ledger-service changes -> impacts payment-service (hop 1) -> impacts api-gateway AND notification-service (hop 2)!
impact_ledger=$(cd "$WS" && "$MARS_BIN" graph impact ledger-service --depth 3 --json 2>&1)
assert_contains "$impact_ledger" '"service": "payment-service"' "impact(ledger-service) includes hop-1 payment-service"
assert_contains "$impact_ledger" '"service": "api-gateway"' "impact(ledger-service) includes hop-2 api-gateway"
assert_contains "$impact_ledger" '"service": "notification-service"' "impact(ledger-service) includes hop-2 notification-service (via payment.settled event)"

# Verify plain-text deps & query exit 0 even when results exist
deps_plain=$(cd "$WS" && "$MARS_BIN" graph deps api-gateway 2>&1)
assert_exit_zero $? "mars graph deps (plain text) exits 0 when edges exist"

q_out=$(cd "$WS" && "$MARS_BIN" graph query payment.settled 2>&1)
assert_exit_zero $? "mars graph query exits 0 when matches exist"
assert_contains "$q_out" "notification-service" "mars graph query finds event consumer"

# Verify manual link & unlink override persistence across re-sync
out=$(cd "$WS" && "$MARS_BIN" graph link notification-service api-gateway -t manual -d "webhook-callback" 2>&1)
assert_exit_zero $? "mars graph link exits 0"
(cd "$WS" && "$MARS_BIN" graph sync --no-codegraph >/dev/null 2>&1)
deps_notif=$(cd "$WS" && "$MARS_BIN" graph deps notification-service --json 2>&1)
assert_contains "$deps_notif" "webhook-callback" "manual link survives mars graph sync"

out=$(cd "$WS" && "$MARS_BIN" graph unlink notification-service api-gateway -d "webhook-callback" 2>&1)
deps_notif_after=$(cd "$WS" && "$MARS_BIN" graph deps notification-service --json 2>&1)
assert_not_contains "$deps_notif_after" "webhook-callback" "mars graph unlink removes manual link"

# Verify exports (mermaid, json, dot)
merm=$(cd "$WS" && "$MARS_BIN" graph export --format mermaid 2>&1)
assert_contains "$merm" "graph LR" "mermaid export starts with graph LR"
assert_contains "$merm" "payment_service" "mermaid export includes payment_service node"

exp_json=$(cd "$WS" && "$MARS_BIN" graph export --format json 2>&1)
assert_eq "Fintech" "$(printf '%s' "$exp_json" | jq -r '.project')" "json export has valid JSON & project name"

exp_dot=$(cd "$WS" && "$MARS_BIN" graph export --format dot 2>&1)
assert_contains "$exp_dot" 'digraph "Fintech"' "dot export generates Graphviz digraph"

finish_suite
