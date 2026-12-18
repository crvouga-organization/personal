# Personal CLI agent notes

- `personal` is a private, source-only CLI: `infra-*` passthroughs, `workstation` and `commands`. It is not published.
- It holds no machine-enrollment commands. Do not add `fleet-*` or `t3-*` commands here.
- Keep every command flat and prefixed by domain (`infra-*`, `workstation`, `commands`). Keep JSON versioned, stdout machine-readable, and errors free of raw command output, credentials and exception messages.
