# Macseed documentation

English is authoritative. Read from product purpose toward technical contracts:

**README / Vision / Product Direction → Architecture → Capture / Restore, CLI or Desktop
→ Core interface / Configuration → source and tests.**

| Document | Owns |
|---|---|
| [Product README](../README.md) | Product introduction and current capabilities |
| [Vision](VISION.md) | Product tagline, scope, capability value criteria and long-term boundaries |
| [Product Direction](PRODUCT-DIRECTION.md) | Approved product priorities, capability visibility, deferrals and agreed delivery sequence; Roadmap owns current execution/status |
| [Architecture](toolkit/ARCHITECTURE.md) | Core, CLI and Desktop responsibilities and invariants |
| [Capture / Restore](CAPTURE-RESTORE.md) | Bundle workflow, reconstruction and secure transfer |
| [CLI Quick Start](getting-started/QUICKSTART.md) | Current CLI setup and recommended workflows |
| [CLI](toolkit/CLI.md) | Commands, terminal behavior, output and exit status |
| [Core application interface](core/APPLICATION-INTERFACE.md) | Implemented Protocol V1, execution and structured results |
| [Internal Shell parser](core/SHELL-PARSER.md) | Native structural helper, protected Core caller, private interface, limits and build pins |
| [Configuration](toolkit/CONFIGURATION.md) | Generated, Blueprint, Bundle and domain data contracts |
| [Secure SSH Identity Migration](toolkit/SSH-IDENTITY-MIGRATION.md) | Secure package and standalone identity commands |
| [Desktop](DESKTOP.md) | Native client presentation, flows and runtime integration |
| [Desktop development](../desktop/Macseed/README.md) | Toolchain, builds, launch, runtime preparation and focused tests |
| [Distribution](DISTRIBUTION.md) | Planned packaging and clean-Mac qualification |
| [Roadmap](../ROADMAP.md) | Major stages, status and product outcomes |
| [TODO](../TODO.md) | Concrete unfinished work |
| [Qualification evidence](qualification/README.md) | Significant dated E2E/integration reports and their verified scope; routine test output is not committed |
| [Changelog](../CHANGELOG.md) | Completed release-visible changes and released history |
| [Contributing](../CONTRIBUTING.md) / [AGENTS](../AGENTS.md) | Contributor/agent workflow and proportional capability qualification |
| [Git Workflow](git/GIT-WORKFLOW.md) | Everyday branches, worktree safety and the dated local checkout example |
| [Release Process](git/RELEASE-PROCESS.md) | Current repository/CLI release procedure |

Module READMEs describe local responsibilities and point to the owning references.
[Russian convenience copies](ru/INDEX.md) are optional, non-authoritative and may
lag behind. New technical documents do not require Russian counterparts.
