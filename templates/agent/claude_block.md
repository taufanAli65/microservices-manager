## MARS Microservices Integration

Before editing code in any repository, check whether the current workspace is registered in MARS:
- Run `mars agent context` (or `__MARS_BIN__ agent context` if `mars` is not in `$PATH`). If it exits non-zero, skip MARS.
- If MARS detects a project:
  1. Read and follow all instructions, rules, and relevant skills listed under the project's convention folder (e.g., `apollo-convention`).
  2. Check cross-service impact via `mars graph deps <service>` or `mars graph impact <service>` before changing shared APIs, gRPC contracts, event topics, or internal packages.
  3. Record any newly discovered runtime cross-service link with `mars graph link <src> <dst> -t <type> -d "<detail>"`.
  4. Never hardcode `main` as the default branch; consult `mars config show` or sync via `mars -a`.
