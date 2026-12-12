# Security policy

MunnaOS Desktop runs a Linux virtual machine on macOS through
Hypervisor.framework. Report suspected vulnerabilities privately.

## Reporting

Use GitHub's **Security → Report a vulnerability** on
`arafsk/MunnaOS-Desktop`, or email the maintainer listed in the repository
profile. Include:

- affected version and macOS version;
- steps to reproduce;
- impact (guest escape, host file access, credential exposure, etc.);
- any proof of concept.

Do not open a public issue for a security report before a fix is available.

## Scope

In scope: the macOS launcher, the VM configuration, the guest integration
(agent, systemd units, provisioning), the base-image build pipeline, and update
delivery.

Out of scope: vulnerabilities in Ubuntu packages or the upstream engine that are
reproducible without MunnaOS-specific code — report those upstream, though we
still want to know if the app's defaults make them worse.

## What we do

- Acknowledge reports within a reasonable time.
- Ship fixes in a patch release; credit reporters unless they prefer anonymity.
- Never require you to send personal data to demonstrate a issue.
