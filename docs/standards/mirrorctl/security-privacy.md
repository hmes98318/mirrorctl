# Security and Privacy

- Never disable package signature verification; keep `gpgcheck`, `gpgkey`, and `Signed-By` settings in rendered repositories.
- Never obtain a signing key from a mirror.
- Use HTTPS for mirrors by default, and use HTTP only after the user chooses it or consents to it. Official sources keep the vendor's default scheme.
- Treat a repository entry as official only when both its host and its repository path match a recognized official source. Preserve every other entry.
- Stop when an official repository section carries credentials or client certificates; never send them to a different host.
- Never `source` or `eval` downloaded content or files found under the inspected root; parse them instead.
- Accept user-supplied mirror URLs only after they pass an allowlist format check.
- Create backup directories with mode `0700`, because repository files can contain credentials.
- Determine the user's location only from local settings and command line options; never query a location service.
- Collect and send no usage data.
