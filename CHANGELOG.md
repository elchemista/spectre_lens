# Changelog

All notable changes to Spectre Lens are documented in this file.

## Unreleased

- Support Lightpanda 1.1 resource and logging flags while retaining the 1.0
  launch options. Report removed storage options before starting the process.
- Return `{:error, {:navigation_failed, reason}}` when CDP reports a failed
  load, including requests blocked by robots.txt.
- Resolve backend node references on both browser versions. Text clicks now
  choose the best matching control or link, with controls winning ties.
- Require WebSockex 0.5.2 or later in the 0.5 series for Elixir 1.20.

## 0.2.3

- Validate tab identifiers and optional fields before projecting portable data.
  Reject process handles, invalid UTF-8 and unsupported reference versions.
- Check tab round trips against the Spectre Server checkpoint format.
- Require erlexec 2.7.x to match the native port protocol used when launching
  Lightpanda. Refresh the locked browser and HTTP dependencies.

## 0.2.2 — 2026-11-29

- Support Spectre 0.5 for Stack integration and verify the Hex dependency.

## 0.2.0

- Register browser tools through the typed Spectre 0.4.1 Stack integration.
  Use `Spectre.Server.call_tool/4` with scoped tool references in place of the
  generated `lens/3` helper and legacy Action-provider registration.
- Use the existing registered GAM executor for bound browser actions and
  paired navigation operations. Resolve browser resources from the calling
  Agent's Stack installation.
- Continue to support the standalone `SpectreLens` API with no core dependency.

## 0.1.0 — 2026-11-17

- Exercise the existing 0.4 branch in CI against explicit compatible source checkouts; refresh obsolete dependency locks.

- Add Apache-2.0 package metadata, source links and explicit distribution files,
  including guides and examples, for release artifact validation.

- Allow paired `open`/`look` GAM bindings for consent-controlled navigation,
  reusing the existing provider and executor. Require distinct host operation
  bindings and preserve cognitive reads for installations without navigation
  bindings. This covers the `look(url)` navigation path as well as `open(url)`.

- Target the Spectre 0.4 Stack contract; satellite package versions remain independent.
- Register generated Server helpers through `tools/1`, with portable results,
  explicit cognitive scheduling and host-bound governed effects.
- Document a runnable Stack → Agent → Server setup, with package-specific
  contracts and links to the shared GAM, Skill and recovery guides. Retained
  standalone and Instance/Run APIs remain documented separately.
- Retain native/direct APIs; installation does not grant authority or consent.
- Close browser resources when the owning caller or Stack supervisor exits.
  The safe-start link previously swallowed supervisor shutdown, so forced
  termination skipped cleanup and left Lightpanda processes running. Cover both
  normal caller exit and supervised shutdown, including real Lightpanda processes.


## Earlier development notes (before the core 0.4 integration)

### Changed

- Raised the Lens package and Stack compatibility contracts to Spectre
  `~> 0.3.2` and resolved the test-only Hex dependency at that version.
- **Breaking (Action boundary only).** Every Lens Action argument is now plain
  JSON, so Spectre 0.3.2 can validate it and `mix spectre.doctor` reports no
  open planner schema. The `:open` Action returns `SpectreLens.TabRef.to_map/1`
  instead of the struct; `:act` takes an object such as
  `%{"type" => "click", "text" => "Sign in"}` instead of a `{:click, ref}`
  tuple; and `opts` is bounded to `timeout`, `max_depth`, `max_pages`,
  `max_links_per_page`, `max_candidates` and `include`. Runtime controls such
  as `network_policy` and `scorer` are no longer reachable from an Action and
  stay with the compiled installation, so a planned Action cannot widen the
  network policy. `SpectreLens.act/3`, `SpectreLens.resolve_tab/2` and the
  `%SpectreLens.TabRef{}` struct are unchanged.
- Added `SpectreLens.TabRef.to_map/1` and `SpectreLens.TabRef.from_map/1`. An
  atom instance id has no JSON form and is rejected rather than stringified,
  since it would not survive the round trip `resolve_tab/2` relies on.

### Fixed

- Declared Action argument schemas that Spectre 0.3.2 accepts. Its new
  JSON-Schema-subset validation runs before every provider execution and
  rejected both a `%SpectreLens.TabRef{}` passed to `look` (a struct is not a
  JSON object) and the atom export types `export` already normalizes.
- Bounded the options an Action may carry. `opts` was previously merged into
  the operation verbatim, so any caller able to plan an Action could override
  the installation's `network_policy`.
- Built the Run conformance fixture through `Spectre.Runtime.admit/3` so it
  carries the start continuation that Run checkpoint schema 3 requires.
- Ran `mix ci` in `:test`; the alias invokes `mix test`, which refuses to start
  in `:dev`.
- Compiled the Stack contract and its Agent binding in one test boundary so
  integrity validation is stable on GitHub Actions' Elixir 1.19/OTP 28 runner.
- Removed ExDoc and the documentation CI job; this GitHub-only distribution
  keeps its documentation as repository Markdown.
- Kept diagnostic endpoint redaction compatible with the opaque `URI` type on
  Elixir 1.19/OTP 28, eliminating the two Dialyzer errors without exposing
  credentials, paths, or query parameters.

## [0.3.0] - 2026-08-13

### Fixed

- Prevented `mix spectre.lens.install` and `mix spectre.lens.doctor` from
  starting the consumer application and its unrelated supervision tree.
- Removed the compile-time and runtime dependency on Spectre. Stack and Action
  integration now binds only when Spectre is separately available, while the
  repository keeps its Hex dependency test-only.
- Hardened CDP commands and event waits against malformed inputs, JSON encoding
  failures, dead transports, invalid discovery endpoints, and malformed browser
  responses without leaking pending callers or crashing the shared connection.
- Made Lightpanda installation race-safe and checksum-preserving through private
  staging directories, atomic destination commits, bounded startup polling, and
  validation of platform, path, timeout, boolean, and downloader boundaries.
- Corrected discovery result ordering, Page polling deadlines and option
  forwarding, selector escaping, session JSON normalization, watcher ownership,
  and malformed `llms.txt` fetcher/header handling.

### Performance

- Bounded selector, document-readiness, and Lightpanda startup polling by the
  actual remaining deadline, and capped runtime worker shutdown by one global
  timeout instead of multiplying it by the number of pending tabs.

### Changed

- Kept Lens distribution GitHub-only without Hex package metadata.
- Resolved the test-only Spectre dependency from Hex with the `~> 0.3.0`
  requirement.
- Raised the Lens package, Action provider, and Stack compatibility contracts
  to `0.3.0` and Spectre `~> 0.3.0`.
- Ran default Credo checks in CI alongside the existing Dialyzer job.

## [0.2.0] - 2026-08-01

### Changed

- Raised the package, Action provider, and Stack compatibility contracts to
  Spectre 0.2.0.
- Verified browser perception, portable Tab references, request guards, and
  staged Action execution against the Spectre 0.2.0 operational runtime.

### Compatibility

- Browser processes and protocol clients remain caller-owned resources and
  are never embedded in core Run or Instance checkpoints.

## [0.1.6] - 2026-07-31

### Changed

- Established a recoverable consolidation baseline with an explicit normative
  public API manifest and uniform release documentation.
- Added no runtime functionality and made no intentional breaking API change.

## [0.1.5] - 2026-07-30

### Changed

- Raised the library and Stack manifest requirement to Spectre 0.1.5.
- Verified that Lens Actions use the core's per-Run Effect ownership while
  browser processes remain caller-owned resources outside Run checkpoints.

## [0.1.4] - 2026-07-30

### Changed

- Updated the library, GitHub dependency source, and Stack manifest for
  Spectre 0.1.4 compatibility.
- Documented the boundary between the core-owned Agent Instance and Lens'
  explicitly started, caller-owned browser runtime.

### Added

- Multi-Run Agent Instance conformance coverage proving that a passive Lens
  installation does not start a browser or own Run scheduling and Agent State.

### Not included

- Autonomous `wake on_change` scheduling and continuity-plane lifecycle remain
  later migration phases.

[Unreleased]: https://github.com/elchemista/spectre_lens/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/elchemista/spectre_lens/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/elchemista/spectre_lens/compare/v0.1.6...v0.2.0
[0.1.6]: https://github.com/elchemista/spectre_lens/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/elchemista/spectre_lens/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/elchemista/spectre_lens/compare/v0.1.3...v0.1.4
