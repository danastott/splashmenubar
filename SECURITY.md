# Security Policy

## Scope

Splash Menu Bar is a single-user, local-only menu bar app. It manages a
`splash serve` process on the same machine and talks to it over `127.0.0.1`
only. Its only outbound network traffic is:

- the app's own update check and the splash version check, which read
  `https://api.github.com/repos/…/releases/latest`
- opening project links (github.com, inco.ai, brew.sh) when you click them

There is no telemetry, analytics, or any other data collection.

Vulnerabilities in [splash](https://github.com/incoai/splash), Homebrew,
macOS, or the model weights are out of scope — report them to the upstream
projects.

## Reporting a vulnerability

**Please do not open a public issue for a security problem.**

1. Preferred: GitHub's private vulnerability reporting — the repository's
   **Security** tab → *Report a vulnerability* (requires the maintainer to
   enable *Settings → Code security → Advanced security → Private
   vulnerability reporting*).
2. Fallback: email **danastott@gmail.com** with a description of the issue,
   the affected versions, reproduction steps, and a suggested fix if you have
   one.

## What to expect

This is a personal, volunteer-maintained project, so there is no formal SLA:

- I aim to acknowledge a report within **7 days**.
- If the issue is confirmed, the fix ships in the next release, as soon as I
  can get to it.
- If a vulnerability can't or won't be fixed (e.g. inherent to the design),
  the report stays private and the limitation is documented here or in the
  README instead.

## By design, not vulnerabilities

- The app is unsigned (ad-hoc signed only) and is intended for use on your
  own machine, by you.
- The app can start, stop, and restart `splash serve`, and read the server's
  status and logs — that is its purpose.
