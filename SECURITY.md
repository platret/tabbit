# Security policy

Tabbit sees what you type, so security and privacy issues matter a lot here. Thank you for helping keep it safe.

## Reporting a vulnerability

Please **do not** open a public issue for security problems.

Report them privately through GitHub Security Advisories:
[Report a vulnerability](https://github.com/platret/tabbit/security/advisories/new)

Please include:

- what the issue is and what an attacker could do with it,
- steps to reproduce, or a proof of concept,
- the Tabbit version (or commit) and your macOS version.

You will get a reply within a few days. Once the issue is confirmed, a fix is prepared and released, and you are credited in the advisory unless you prefer not to be.

## What counts

Examples of issues we want to hear about:

- typed text being written to disk (other than the words and phrases Tabbit has learned or you added, which you can see and delete in Settings), logged, or sent over the network,
- text read from password or one-time-code fields,
- screen context being kept after use,
- model downloads or update checks that could be tampered with,
- anything that lets another app or website read what Tabbit sees.

## Supported versions

Tabbit has not had its first release yet. Until it does, fixes land on `main`. After that, security fixes go into the latest release.
