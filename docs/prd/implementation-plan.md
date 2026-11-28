# PRD: Workstation Bootstrap — Scope and Implementation Plan

| | |
|---|---|
| **Status** | Draft v2 (open questions resolved) |
| **Owner** | Repo owner |
| **Last updated** | 2026-11-28 |
| **Repo** | `~/dev/dotfiles` (public) |
| **Related** | [README](../../README.md), [CLAUDE.md](../../CLAUDE.md) (module conventions and pitfalls) |

---

## 1. Summary

This repo takes a machine from a fresh install to a productive workstation with
one command: `git clone` + `./install.sh`. It covers two platforms:

- **Ubuntu** (work): DoD CAC access, a macOS-like keyboard, desktop apps, and the dev toolchain.
- **macOS** (personal): the same shell, editor, and CLI tools, so muscle memory carries over.

**Operating context.** The Ubuntu machines are personally managed laptops and
desktops. They connect to commercial networks (not DoD networks) and go home
with their owners. CAC is used only to reach CAC-enabled websites over the
internet. So there is no IT-imposed software policy to follow, but the machines
need a take-home security baseline (Phase 3.2).

It has two layers:

1. **System layer** (`install.sh` + `setup/modules/`): packages, apps, fonts, keyboard, CAC.
2. **Config layer** (GNU Stow packages `zsh/`, `git/`, `vim/`, `tmux/`): dotfiles linked into `~`.

This document sets the scope, lists what exists today, and orders the remaining
work into phases. **The ordering principle is: make it testable, then make the
contracts stable, then add features, then share it.** Each phase leaves the repo
working and shippable.

## 2. Problem

- New Linux workstations are set up often, by hand, from memory. That is slow,
  and the result differs from machine to machine.
- Linux gets in the way of a user whose muscle memory comes from macOS
  (shortcuts, fonts, missing apps, CAC friction).
- CAC setup is fiddly and security-sensitive. Done by hand, it gets done
  insecurely (unverified cert bundles, every cert trusted as a root).
- The first version of the scripts had bugs that only showed up when run for
  real, and there was no safe place to run them.

## 3. Goals and non-goals

### Goals
| # | Goal | Measure |
|---|------|---------|
| G1 | Fresh Ubuntu 26.04 desktop to productive in one command | ≤ 30 min unattended after `sudo` + sign-ins; ≤ 5 manual steps |
| G2 | Safe to re-run | A second run changes nothing and reports every step as `skip`/`ok` |
| G3 | Same shell experience on macOS and Ubuntu | Same `.zshrc`, tools, prompt, font, editor |
| G4 | CAC works in Chrome with verified DoD certs | `./install.sh cac --check` passes with reader + card |
| G5 | Every change is tested before merge | CI required on PRs; full VM run before releases |
| G6 | Easy to extend | A new module is one file that follows the contract (§7) |
| G7 | Shareable with a team later | Team layer and personal layer can be separated without a rewrite |

### Non-goals (for now)
- Managing a fleet of machines, or enforcing configuration over time (that would be Ansible's job; see Phase 5).
- Hardening and compliance (STIG). That belongs to IT's tooling, not personal setup.
- Distros other than Ubuntu/Debian, or Linux on ARM.
- Secrets management. Secrets stay machine-local in `~/.zsh_modules/` and are never tracked.
- Connecting to DoD networks, or meeting DoD network-connection requirements.

## 4. Users

| User | Needs | Status |
|------|-------|--------|
| **Owner** (primary) | Rebuild an Ubuntu work machine or a Mac fast; macOS-like ergonomics on Linux; CAC | Active |
| **Teammates** (secondary) | Same system layer, their own identity and personal config | Future (Phase 4+) |

## 5. Scope

### 5.1 In scope

| Area | Ubuntu | macOS |
|------|--------|-------|
| System packages | apt (`packages`) | Homebrew |
| CLI tools | Linuxbrew (`brew`) | Homebrew (`brew`) |
| Shell | zsh login shell, Zinit, Powerlevel10k | same |
| Dotfiles | Stow: zsh, git, vim, tmux | same |
| Editor | VS Code (Microsoft apt repo) | VS Code (cask) |
| Font | FiraCode Nerd Font, set in Ptyxis/GNOME Terminal | FiraCode Nerd Font (cask) |
| AI tooling | Claude Code, Gemini skills template | same |
| Desktop apps | `setup/linux/apps.txt` (apt repos, .deb, snap, flatpak) | `brew/Brewfile` |
| Keyboard | keyd: Alt = Cmd, Super = Option | native |
| CAC | Chrome + verified DoD PKI + OpenSC + pcscd | out of scope |
| Security baseline | Firewall, automatic security updates, screen lock, disk-encryption check | FileVault/firewall checks (later) |
| Testing | Docker in CI, KVM desktop VM locally | GitHub macOS runner + Tart macOS VMs on Apple Silicon; real runs on M4 Mac mini / M4 MacBook Pro |

### 5.2 Out of scope
Fleet management, compliance hardening (STIG), DoD network connectivity,
Windows, Linux distros outside the Debian family, and storing secrets.

## 6. Current state (as of 2026-11-28, after PR #2)

### 6.1 Inventory

| Module | Group | OS | Tested how | Confidence |
|--------|-------|----|------------|------------|
| `packages` | core | linux | Not run since the refactor | Medium (same apt list as before) |
| `brew` | core | any | Not run since the refactor | Medium |
| `shell` | core | any | No-op path only | Medium |
| `dotfiles` | core | any | **Live run on host** (removed the legacy link, restowed) | High |
| `claude` | core | any | No-op path only | Medium |
| `templates` | core | any | Not run | Medium |
| `fonts` | core | any | Live run (found and fixed a `grep -q` bug); detection re-verified | Medium-high |
| `vscode` | core | any | No-op path only | Medium |
| `apps` | extra | linux | `--dry-run` + parser tests | Medium |
| `keyd` | extra | linux | **Never run** | Low |
| `cac` | extra | linux | Bundle verification + tamper test; `--check` on real hardware | High |

Totals: about 1,300 lines of bash. CI: shellcheck, plus a read-only smoke test
on Ubuntu and macOS bash 3.2.

### 6.2 Known gaps
1. No fresh-machine test. Everything install-side is unproven end to end.
2. No checks after an install (nothing asserts "zsh is the login shell", "keyd is active"…).
3. Module flags aren't uniform: only `cac` has `--check` and only `apps` has `--dry-run`.
4. `.deb` downloads (Discord, Proton Mail, Docker Desktop) and the `curl | bash` installers are only protected by HTTPS.
5. `main` accepts direct pushes (no branch protection). (LICENSE: MIT, added 2026-11-28.)
6. Personal and shareable parts are mixed in one repo (git identities, Gemini skills path).
7. macOS install paths have never been run since the refactor.
8. No security baseline for machines that leave the office (firewall, updates, screen lock, encryption check).

## 7. Design principles (the module contract)

These rules keep the system simple as it grows, and each one prevents a class of
bug seen so far.

1. **One module = one concern = one file** (`setup/modules/NN-name.sh`). Run order comes from `NN`.
2. **Safe to re-run.** Detect first, act only when needed, `skip` otherwise.
3. **Standalone.** Every module runs on its own: `bash setup/modules/NN-name.sh`.
4. **Self-describing.** The `# @os`, `# @group`, `# @desc` headers drive `install.sh --list`.
5. **Non-root.** Run as the user; escalate per command with `sudo`.
6. **Verify what you download.** Use signed apt repos where they exist; pin checksums/fingerprints where they don't.
7. **Fail loudly, early, in one place.** `run_step` logs each step and shows the log tail on failure.
8. **Public-repo hygiene.** No secrets, no employer names, no absolute home paths; machine-local files stay untracked.
9. **Known pitfalls are lint rules.** The `grep -q`/pipefail, process-substitution `die`, `[[ ]] &&` at the end of a function, and subshell cleanup rules in CLAUDE.md get enforced by tests (Phase 2).

## 8. Implementation plan

Ordering rationale:

- **Phase 0 → 1:** test infrastructure comes before anything else. Every bug so far was found by running for real, so a safe place to run things removes the largest source of bugs.
- **Phase 2:** stabilize the module contract before adding modules. Fixing the interface once is cheaper than retrofitting it into 20 modules.
- **Phase 3:** features come after testing and contracts. Each new module arrives with its own checks.
- **Phase 4:** separate the personal and team layers before sharing, so nothing personal leaks and teammates don't fork.
- **Phase 5:** Ansible only if the gate in 4.6 is met. Until then, bash is simpler.

Each step is sized to be one PR.

---

### Phase 0 — Housekeeping (½ day)

**Goal:** a clean base: merged, licensed, protected.

| Step | Work | Done when |
|------|------|-----------|
| 0.1 | ~~Merge PR #2~~ | ✅ 2026-11-28 (rebase-merged) |
| 0.2 | ~~Remove VMware Workstation~~ (broken on kernel 7.0, replaced by KVM) | ✅ 2026-11-28 |
| 0.3 | ~~Add a LICENSE~~ (MIT) | ✅ 2026-11-28 |
| 0.4 | ~~Protect `main`~~: ruleset `protect-main` requires a PR, the `lint` checks (strict), linear history; no force pushes or deletion; no bypass | ✅ 2026-11-28 |
| 0.5 | Add this PRD to `docs/prd/` and link it from the README | Merged (same PR as 0.3) |

**Risks:** none significant.

---

### Phase 1 — Test harness (1–1.5 days) · *highest priority*

**Goal:** any branch can be run against a fresh Ubuntu desktop with one command,
and core modules are checked in CI on every PR.

| Step | Work | Done when |
|------|------|-----------|
| 1.1 | **Host setup:** install `libvirt-daemon-system virt-manager virtinst`; add the user to the `libvirt` group; download the Ubuntu 26.04.1 desktop ISO and check its SHA256 | `virsh list` works without sudo · ✅ 2026-11-28 |
| 1.2 | **Golden VM:** `test/vm/create.sh` (UEFI, 6 GB RAM, 4 vCPU, 40 GB disk; the 26.04 installer stalls at 4 GB); one manual install (user, password, enable SSH); snapshot `fresh` | `virsh snapshot-list` shows `fresh` · ✅ 2026-11-28 |
| 1.3 | **`test/verify.sh`:** checks after an install, one function per module (login shell is zsh; stow links resolve into the repo; `code`, `brew`, `claude` exist; the font is known to fontconfig; keyd is active; cac `--check` passes). Read-only, exits non-zero on failure | Runs on the host; reports pass/fail per module · ✅ 2026-11-28 |
| 1.4 | **`test/vm/run.sh [modules]`:** revert `fresh`, boot, wait for SSH, copy the working tree, run `./install.sh -y <modules>`, run `verify.sh`, fetch the log, shut down | One command produces a pass/fail and a log · ✅ 2026-11-28 |
| 1.5 | **Second-run check:** `run.sh` runs install twice and fails if the second run changes anything | Re-running is proven safe · ✅ 2026-11-28 |
| 1.6 | **Docker tier:** `test/docker/Dockerfile` (ubuntu:26.04 + systemd + a non-root sudo user); CI job runs `packages brew dotfiles templates claude vscode` + `verify.sh` | CI job green on PRs |
| 1.7 | **CAC passthrough:** `test/vm/usb-reader.xml` (vendor `04e6`, product `5116`); `run.sh --with-reader` | `cac --check` passes inside the VM |
| 1.8 | **Manual checklist** `test/MANUAL.md`: what only a person can judge (keyd feel, GNOME shortcuts, terminal copy/paste, the font looks right) | Checklist exists, linked from the PR template |
| 1.9 | **macOS VM tier:** on the M4 Mac mini, [Tart](https://tart.run) (Apple Virtualization framework, scriptable, OCI images) with a clean macOS VM; `test/vm-macos/run.sh` mirrors `test/vm/run.sh` (clone fresh VM → run → verify → delete). Apple's license allows up to 2 macOS VMs per Mac | Core passes `verify.sh` in a fresh macOS VM |

**Exit criteria:** a full `./install.sh core apps keyd cac` passes `verify.sh` in
the Ubuntu VM, core passes in the macOS VM, and the second run reports no
changes on both. Every bug found is fixed in
Phase 2, step 2.1.

**Risks / mitigations**
- *The VM uses too much RAM (14 GB host).* Run one VM at a time, stop Docker Desktop during VM runs, give the VM 4 GB.
- *A desktop install isn't scriptable at first.* Install by hand once and snapshot it; automate later (Phase 3.7).

---

### Phase 2 — Harden the existing modules (1–2 days)

**Goal:** every module follows one contract, so adding modules later is
mechanical and safe.

| Step | Work | Done when |
|------|------|-----------|
| 2.1 | Fix everything Phase 1 found | VM run green |
| 2.2 | **Uniform flags:** every module supports `--check` (read-only status, exit 0/1) and `--dry-run` (print planned changes). Handle them in `common.sh` so each module only writes `do_check`/`do_plan` | `./install.sh all --check` works |
| 2.3 | **`./install.sh doctor`:** runs every module's `--check` and prints one health table | One command answers "what's wrong with this machine?" |
| 2.4 | **Pin downloads:** add a `sha256=` option to `apps.txt` `deb` lines where vendors publish checksums; document the rest as accepted risk | Each download is either verified or listed as an accepted risk |
| 2.5 | **Lint the known pitfalls:** a CI step that greps for `\| *grep -q`, `< <(resolve`, and `make_workdir` inside step functions | CI fails if a pitfall comes back |
| 2.6 | **macOS real run:** after the Tart VM passes (1.9), run core on the M4 Mac mini, then the M4 MacBook Pro (daily driver last) | `brew`, `dotfiles`, `fonts`, `vscode` proven on both Macs |
| 2.7 | **Config overrides:** read user overrides from `~/.config/dotfiles/config.sh` (font, extra apps manifest, modules to skip), so personal choices don't need repo edits | Documented; covered by `verify.sh` |

**Exit criteria:** all modules pass `--check` and `--dry-run` tests in CI and
the VM; `doctor` is green on the owner's machine.

---

### Phase 3 — Close the remaining Linux productivity gaps (ongoing, 1 PR per item)

**Goal:** remove the remaining ways Linux slows the owner down. Each item is a
new module (or a change to one) with its own checks in `verify.sh` and its own VM
test. Ordered by impact over effort.

| Step | Module | What | Why |
|------|--------|------|-----|
| 3.1 | `gnome` | GNOME settings as code, **starting from the owner's machine**: a full `dconf dump /` was captured on 2026-11-28 (275 lines, kept untracked at `~/.local/state/linux-setup/gnome-snapshot/`). Review it into a tracked allowlist of keys (`setup/linux/gnome/settings.ini`: dock, tiling, keyboard, touchpad, night light, shortcuts, Ptyxis). Never commit the raw dump: it holds recent files, paths and device-specific values. Load with `dconf load`, and verify by diffing just those keys | The biggest remaining manual setup after install |
| 3.2 | `security` | Take-home baseline: `ufw` on (deny inbound), `unattended-upgrades` for security updates, screen lock + idle timeout, `fwupd` firmware updates, **check** (not enable) that the disk uses LUKS full-disk encryption and warn loudly if not | These machines leave the office; encryption can only be chosen at install time |
| 3.3 | `gnome-ext` | GNOME extensions from the snapshot (9 enabled, including `rectangle@acristoffers.me`, `tiling-assistant`, `ubuntu-appindicators`), installed and enabled via `gnome-extensions` / Extension Manager | Replaces macOS apps from the Brewfile (Rectangle, Caffeine) |
| 3.4 | `firefox-cac` | CAC in snap Firefox (p11-kit + DoD certs in the Firefox profile) | Some CAC sites work better in Firefox |
| 3.5 | `keyd` v2 | Per-app tuning after real use (browser tab switching, VS Code), learned from the 1.8 checklist | Make the Cmd layer feel native |
| 3.6 | `ssh` | SSH key generation + agent, `gh` SSH key upload (prompted) | Removes a manual first-day step |
| 3.7 | `test/vm` | Automate the golden VM build with Ubuntu autoinstall | Removes the last manual step from testing |

**Rule for this phase:** a module merges only with `verify.sh` checks and a
green VM run. New ideas get added to this table, not started ad hoc.

---

### Phase 4 — Prepare for team sharing (2–3 days) · *gated: start when a teammate wants it*

**Goal:** split the repo so the system layer can be shared without the
personal layer.

| Step | Work | Done when |
|------|------|-----------|
| 4.1 | ~~Check policy~~: resolved 2026-11-28. Team machines are personal, on commercial networks, not DoD-connected, so no IT approval is needed. The team agrees a shared baseline instead | ✅ |
| 4.2 | **Split the layers:** move `setup/` (minus personal choices) into an org-owned `workstation` repo; this repo keeps dotfiles and calls the team repo as its first step | Each repo works on its own |
| 4.3 | **Shared baseline app list:** the team `apps.txt` holds only what everyone uses (agreed in a PR); personal apps move to each person's override manifest (2.7) | Agreed by the team |
| 4.4 | **Contributor docs:** CONTRIBUTING (module contract, test procedure, PR template with the manual checklist) | A teammate can add a module without help |
| 4.5 | **Identity-free defaults:** no personal names, emails, or paths in the team repo; per-user values come from a prompt or a config file | CI check greps for personal identifiers |
| 4.6 | **Ansible decision gate:** move the team repo to Ansible if **any** of these hold: ≥ 3 users; machines must stay in a known state over time; the team wants a checked security baseline across machines; RHEL/other distros enter scope | Decision recorded in §11 |

---

### Phase 5 — Team rollout on Ansible (3–5 days) · *conditional on 4.6*

**Goal:** the team system layer becomes declarative and testable on many
machines.

| Step | Work |
|------|------|
| 5.1 | A bash starter script installs `ansible-core` via `uv tool` and runs the playbook locally (`ansible-pull` optional) |
| 5.2 | Port modules to roles, one at a time: packages → vscode → fonts → apps → keyd → cac (the cac bundle verification stays a script, called by a task) |
| 5.3 | Molecule tests that reuse the Phase 1 targets (Docker driver for CI, libvirt driver for the desktop VM) |
| 5.4 | Run bash and Ansible in parallel for one release; retire each bash module once its role passes the same `verify.sh` |
| 5.5 | Optional: host list for multiple machines; run the security baseline (3.2) as a role on every machine |

Personal dotfiles stay on bash + Stow.

---

## 9. Testing strategy

| Tier | Where | When | Covers |
|------|-------|------|--------|
| Lint | CI | Every push/PR | shellcheck, pitfall greps, `bash -n` |
| Smoke | CI, Ubuntu + macOS | Every push/PR | `--list`, argument parsing, unknown-module rejection, bash 3.2 compatibility |
| Container | CI (Docker + systemd) | Every PR (Phase 1.6) | apt/brew/stow/templates/claude/vscode + `verify.sh` |
| VM (Ubuntu) | Local KVM, `fresh` snapshot | Before merging anything that changes install steps; before releases | Everything, including GNOME, keyd, snap, login shell, second-run check |
| VM (macOS) | Tart on the M4 Mac mini | Before merging changes to macOS paths | Core modules on a clean macOS, second-run check |
| Real Macs | M4 Mac mini, then M4 MacBook Pro | After the macOS VM passes | Final check on real hardware, daily driver last |
| Hardware | VM + USB passthrough | Changes to `cac` | Reader + card, `cac --check` |
| Manual | `test/MANUAL.md` | Changes to keyd/fonts/GNOME | Things only a person can judge |

## 10. Risks

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| A remap locks out the keyboard | Low | High | keyd panic sequence (Backspace+Escape+Enter), `keyd --uninstall`, test in VM first |
| A vendor URL or repo changes | Medium | Medium | Downloads fail loudly; container/VM runs catch it; repo recipes in one file |
| DoD changes the cert bundle format or signing root | Low | High | Pinned-root mismatch fails closed with instructions; `cac --check` |
| An installer edits the tracked `.zshrc` | Medium | Medium | Checksum warning in `claude`; extend to every module in 2.x |
| A laptop is lost or stolen off-site | Medium | High | Security baseline (3.2): checks full-disk encryption, screen lock, firewall; encryption must be chosen at install time, so the setup guide says so up front |
| The raw GNOME snapshot gets committed | Low | Medium | Stored outside the repo (`~/.local/state/…`, mode 600); only a reviewed allowlist is tracked |
| Personal data leaks into the public repo | Low | High | Hygiene rules (§7.8); CI identifier grep (4.5) |
| Bash gets hard to maintain as it grows | Medium | Medium | Module contract, pitfall lint, Ansible gate (4.6) |

## 11. Decision log

| Date | Decision | Why |
|------|----------|-----|
| 2026-11-28 | Merge the workstation scripts into the dotfiles repo | One clone, one command |
| 2026-11-28 | Stay on bash + Stow for now; Ansible only through gate 4.6 | One user, two OSes, bare-metal start; Ansible's strengths show with teams |
| 2026-11-28 | Test on KVM/libvirt + Docker, not VMware | KVM is in the kernel (doesn't break on kernel updates), scriptable, free; VMware was broken on kernel 7.0 |
| 2026-11-28 | FiraCode Nerd Font, Ptyxis terminal | The owner's existing choice |
| 2026-11-28 | Prefer vendor apt repos over Flatpak | Matches the existing machine; updates via apt |
| 2026-11-28 | Rebase-merge PRs | Keeps `main` linear with conventional commits |
| 2026-11-28 | License: MIT | Simple and permissive; lets teammates reuse the code |
| 2026-11-28 | Machines are personal, commercial-network, take-home; no IT policy gate | Owner's statement; replaces the ISSO check with a security baseline |
| 2026-11-28 | macOS testing: Tart VMs on the M4 Mac mini, then real runs on both M4 Macs | Both Macs available; Tart is scriptable, like the KVM tier |
| 2026-11-28 | GNOME settings start from a snapshot of the owner's machine | Captures settings already tuned by hand; reviewed before tracking |

## 12. Open questions

Resolved 2026-11-28 (see §11): license (MIT), IT policy (none; personal
machines), Mac availability (M4 Mac mini + M4 MacBook Pro), GNOME starting
point (snapshot of the owner's machine).

Still open:
1. Which GNOME settings in the snapshot are personal preferences and which belong in a shared team baseline? (Decide during 3.1 review; matters for Phase 4.)
2. Should the security baseline (3.2) *enforce* settings, or only report them? Suggested: enforce firewall/updates/screen lock, report-only for encryption.

## 13. Success metrics

- **Time to productive:** fresh Ubuntu to working in ≤ 30 min unattended (measured in the VM, Phase 1).
- **Safe re-runs:** the second run in the VM reports zero changes.
- **Quality:** zero regressions reach `main` once CI + VM gating is in place; bugs found per VM run trend toward zero.
- **Extensibility:** a new module (Phase 3) takes ≤ 1 PR and touches ≤ 3 files (module, `verify.sh`, docs).
