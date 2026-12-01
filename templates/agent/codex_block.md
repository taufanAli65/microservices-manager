## MARS Microservices Integration

Check if the current repository is managed by MARS via `mars agent context` (fallback: `__MARS_BIN__ agent context`). If non-zero, skip MARS.

When inside a MARS-managed project:
1. Follow all instructions, rules, and relevant skills located in the project's configured convention folder (e.g., `apollo-convention`).
2. Check cross-service impact using `mars graph deps <service>` and `mars graph impact <service>` before altering HTTP routes, gRPC definitions, event topics, or shared internal packages.
3. Persist newly discovered cross-service links with `mars graph link <src> <dst> -t <type> -d "<detail>"`.
4. Respect configured branch policies (`mars config show` / `mars -a`) rather than assuming `main`.
