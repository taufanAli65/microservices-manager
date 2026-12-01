## MARS Microservices Integration

When operating inside any workspace directory, check whether it belongs to a registered MARS project by running `mars agent context` (fallback: `__MARS_BIN__ agent context`). If it exits non-zero, skip MARS.

When MARS detects a project:
1. Read and follow all instructions, rules, and relevant skills from the project's configured convention folder (e.g., `apollo-convention`).
2. Inspect cross-service blast radius via `mars graph deps <service>` or `mars graph impact <service>` before modifying APIs, gRPC contracts, event topics, or shared packages.
3. Combine `codegraph` (intra-service) with `mars graph` (cross-service) and record newly discovered links via `mars graph link`.
4. Respect configured branch policies (`mars config show` / `mars -a`).
