# Passwordless — Security & Modernization Check-Up

- **Repository:** `mikker/passwordless` (`master` at `5bed5df`)
- **Working branch:** `checkup/modernize-security` (7 commits, unpushed; this report is untracked)
- **Environment:** Ruby `4.0.10`, Bundler `4.0.20`, Rails `8.1.4.1`

---

## Executive Summary

Passwordless is a small, well-structured Rails engine with a clean core design: tokens are stored as HMAC-SHA256 digests keyed from `secret_key_base`, sessions are publicly addressed by random UUIDs, `reset_session` runs on sign-in and sign-out, and `SecureRandom` is used for token generation.

However, a line-by-line review surfaced several real security weaknesses and modernization gaps:

- **High:**
  1. `destination_path` validation only checked `uri.host.nil? || uri.host == request.host`, allowing `javascript:` / `data:` URIs, opaque `https:evil.com` redirects, and cross-port redirects. (**Fixed** in `33b7662`.)
  2. `GET /:resource/sign_in/:id/:token` and `GET /:resource/sign_out` mutate state on `GET`. Email link scanners/prefetchers (Microsoft Defender Safe Links, Mimecast, Slack/Teams unfurlers) issue full `GET` requests, burning single-use magic links; `GET /sign_out` enables trivial cross-site login-CSRF logout via `<img src=".../sign_out">`. (**Recommended** — breaking route/flow change.)
  3. Default 6-character alphanumeric token (`36^6 ≈ 2.18B` combinations) paired with an un-rate-limited confirmation endpoint and a per-request `BCrypt::Password.create` delay that ties up Puma threads (a CPU DoS vector if an attacker spams invalid guesses) without an attempt counter or lockout per session. (**Recommended** — breaking/architectural.)
- **Medium:**
  4. `Session#authenticate` used `==` instead of constant-time comparison, and `Session#claim!` had a TOCTOU race (`claimed?` then `touch(:claimed_at)`). (**Fixed** in `c0deb76`.)
  5. `sign_in` preserved all pre-login session keys across `reset_session` (`old_session.each_pair`), weakening session fixation protection if the host app stores sensitive state in the session pre-login. (**Recommended** — judgement-heavy because host apps may rely on flash/redirect keys.)
  6. User enumeration is enabled by default (`paranoid: false`, returning `404` vs `302`), and even with `paranoid: true`, `POST /sign_in` has a timing/behavior gap (`deliver_now` runs synchronously only for existing users) and creates orphaned `Passwordless::Session` rows with `authenticatable_id = NULL` (which also crashes if `email_field` is not `:email`). (**Partially fixed** in `ff93c37`; timing/DB-bloat **recommended**.)
  7. `sign_in` called `claim!` *before* checking `timed_out?`, marking expired sessions as claimed and misleading subsequent error handling. (**Fixed** in `53a77d1`.)
  8. `TokenDigest.key` caches a single static key derived from `Rails.application.secret_key_base` with no rotation support; `config.default_from_address` defaults to `"CHANGE_ME@example.com"`. (**Recommended**.)
- **Low / Modernization:**
  9. `find_authenticatable` interpolated `email_field` unquoted into SQL; `normalized_email_param` raised `NoMethodError` (500) on missing email param; `email_field` raised `NameError` (`MissingEmailFieldError` instead of `Errors::MissingEmailFieldError`); `BCrypt::Password.create(nil)` / `OpenSSL::HMAC.hexdigest(..., nil)` raised 500 on missing token param. (**Fixed** in `ff93c37` and `659e34e`.)
  10. `Rakefile` loaded deprecated `rails/tasks/statistics.rake` (removed in Rails 8.2) and `test_helper.rb` used deprecated `SimpleCov.add_filter`. (**Fixed** in `d9391f0`.)
  11. `passwordless.gemspec` lacked `metadata` (`rubygems_mfa_required`, `source_code_uri`, `changelog_uri`, `bug_tracker_uri`), `required_ruby_version`, and still declared `rails >= 5.1.4` (unmaintained since 2020). Metadata/MFA **fixed** in `321e4a2`; Ruby/Rails floor bumps **recommended** for next minor/major release.
  12. CI matrix tests EOL Ruby 3.0–3.1 and EOL Rails 6.1–7.1 while omitting Rails 7.2, Rails 8.0/8.1, Ruby 4.0, and pinning GitHub Actions by floating tag (`@v6`, `@v1`) instead of commit SHA. `CHANGELOG.md` is 9 commits behind `master`. (**Recommended**.)

All 7 safe fixes are committed on `checkup/modernize-security` with regression tests. The suite passes with zero warnings: **76 runs, 250 assertions, 0 failures, 0 errors, 0 skips**.

---

## Findings Table

Sorted by severity (`High` → `Info`). Status indicates whether fixed on this branch or left as a recommendation.

| # | Severity | Area | Location | Finding & Realistic Exploit Scenario | Status |
|---|----------|------|----------|--------------------------------------|--------|
| 1 | **High** | Open redirect / XSS | `app/controllers/passwordless/sessions_controller.rb:124-129` | `passwordless_query_redirect_path` checked only `uri.host.nil? \|\| uri.host == URI(request.url).host`. `destination_path=javascript:alert(1)` has `host == nil` and passes; `https:evil.com` (opaque URI) has `host == nil`; `///evil.com` has `host == nil`; `http://example.com:8080` passes port check. An attacker sends a phishing link `.../sign_in/:id/:token?destination_path=javascript:...` or `https:evil.com` to hijack post-login navigation. | **Fixed** (`33b7662`) |
| 2 | **High** | CSRF / Link scanners | `lib/passwordless/router_helpers.rb:35-37`, `app/controllers/passwordless/sessions_controller.rb:88-98` | Magic-link confirmation (`GET /:resource/sign_in/:id/:token`) and sign-out (`GET /:resource/sign_out`) mutate state on `GET`. Corporate email security scanners (Defender Safe Links, Mimecast, Proofpoint) perform full `GET` requests (not just `HEAD`), silently claiming and burning single-use tokens before the user clicks. Separately, any third-party page can force sign-out via `<img src="https://app.example/users/sign_out">` (login CSRF / DoS). | **Recommended** |
| 3 | **High** | Brute force / CPU DoS | `lib/passwordless/short_token_generator.rb:5`, `app/controllers/passwordless/sessions_controller.rb:146-151` | Default token is 6 uppercase alphanumeric chars (~31 bits). There is no attempt limit or lockout on a session (`PATCH /sign_in/:id`), and `combat_brute_force_attacks` runs `BCrypt::Password.create(token)` (~250ms CPU) synchronously on every request. An attacker who knows a session UUID (or opens their own) can saturate Puma worker threads with cheap parallel requests (CPU DoS), while distributed guessing against a leaked/known session UUID faces no cap. | **Recommended** |
| 4 | **Medium** | Timing / Race condition | `app/models/passwordless/session.rb:36-38,48-51` | `Session#authenticate` used `==` (non-constant-time) to compare HMAC digests. `Session#claim!` checked `claimed?` in Ruby then called `touch(:claimed_at)`, creating a TOCTOU race where two concurrent requests with the same magic link can both sign in even when `restrict_token_reuse = true`. | **Fixed** (`c0deb76`) |
| 5 | **Medium** | Session fixation | `lib/passwordless/controller_helpers.rb:71-76` | `sign_in` copies every key from the pre-login `session` hash back after `reset_session`. While Rails rotates the session ID, any attacker-planted session data (e.g., cart, impersonation, or app-specific flags set before login) survives authentication. | **Recommended** |
| 6 | **Medium** | User enumeration | `lib/passwordless/config.rb:46`, `app/controllers/passwordless/sessions_controller.rb:21-47,212-222` | `paranoid` defaults to `false`, returning HTTP `404` and an explicit "We couldn't find a user" message for unknown emails. Even when `paranoid: true`, `after_session_save` defaults to synchronous `deliver_now` (SMTP round-trip only for valid emails → clear timing oracle), and `handle_resource_not_found` saves a `Passwordless::Session` with `authenticatable_id = NULL` (unbounded table growth on spam) and hard-coded `email:` attribute (crashes on custom `passwordless_with` columns). | **Partially fixed** (`ff93c37`: dynamic `email_field`); timing/DB-bloat **Recommended** |
| 7 | **Medium** | Token lifecycle | `lib/passwordless/controller_helpers.rb:66-69` | `sign_in` called `passwordless_session.claim!` *before* raising `SessionTimedOutError` if `timed_out?`. Submitting an expired token mutated `claimed_at`, so a retry or audit log saw the session as claimed rather than timed out. | **Fixed** (`53a77d1`) |
| 8 | **Medium** | Misconfiguration / Key rotation | `lib/passwordless/config.rb:27`, `lib/passwordless/token_digest.rb:14-16` | `default_from_address` defaults to `"CHANGE_ME@example.com"` (silent misconfiguration in production if not overridden). `TokenDigest.key` memoizes a single key from `secret_key_base` with no rotation/fallback; rotating `secret_key_base` immediately invalidates all in-flight tokens. | **Recommended** |
| 9 | **Low** | Input handling / SQL quoting | `app/controllers/passwordless/sessions_controller.rb:200-239,150`, `lib/passwordless/token_digest.rb:11` | `find_authenticatable` interpolated `email_field` without `quote_column_name`. Missing `email` or `token` params caused `NoMethodError` / `TypeError` (HTTP 500) in `normalized_email_param`, `BCrypt::Password.create`, and `OpenSSL::HMAC.hexdigest`. `email_field` rescued `NoMethodError` and referenced `MissingEmailFieldError` instead of `Errors::MissingEmailFieldError` (raising `NameError`). | **Fixed** (`ff93c37`, `659e34e`) |
| 10 | **Low** | Session cleanup / DB bloat | `db/migrate/20171104221735_create_passwordless_sessions.rb`, `app/models/passwordless/session.rb` | No index on `token_digest` or `expires_at`, yet `token_digest_available?` queries `WHERE expires_at > ? AND token_digest = ?` on every session creation (full table scan on large tables). No built-in cleanup task for expired/claimed sessions. | **Recommended** |
| 11 | **Low** | Deprecations | `Rakefile:17`, `test/test_helper.rb:7` | `load("rails/tasks/statistics.rake")` emits a Rails 8.2 removal warning on every `rake` invocation; `SimpleCov.add_filter` emits a deprecation warning under SimpleCov 1.3+. | **Fixed** (`d9391f0`) |
| 12 | **Low** | Gem packaging | `passwordless.gemspec` | Missing `metadata` (`rubygems_mfa_required`, `source_code_uri`, `changelog_uri`, `bug_tracker_uri`), missing `required_ruby_version`, and overly wide `rails >= 5.1.4` constraint. | **Partially fixed** (`321e4a2`: metadata + MFA); version floors **Recommended** |
| 13 | **Low** | CI & supply chain | `.github/workflows/ci.yml`, `gemfiles/` | GitHub Actions are pinned to floating major tags (`actions/checkout@v6`, `ruby/setup-ruby@v1`) rather than commit SHAs, and `ci.yml` lacks explicit `permissions: contents: read`. Matrix tests EOL Ruby 3.0–3.1 and EOL Rails 6.1–7.1, omits Rails 7.2 / 8.0 / 8.1 and Ruby 4.0. | **Recommended** |
| 14 | **Info** | Dependencies & tooling | `Gemfile`, `test/test_helper.rb`, `CHANGELOG.md` | `codecov` gem (`0.2.12`, deprecated by Codecov in favor of their uploader action) is still in `Gemfile`. No RuboCop / StandardRB linter is configured (only `.rubyfmtignore` remains). `CHANGELOG.md` hasn't been updated since `v1.8.1` (9 commits on `master`, including sign-out expiry and `SecureRandom` token generation). | **Recommended** |
| 15 | **Info** | Rails / Zeitwerk / Views | `app/views/passwordless/`, `lib/generators/passwordless/views_generator.rb` | Checked for XSS, mass assignment, mail header injection, and Zeitwerk compatibility. Views use ERB auto-escaping and `form_with` with CSRF tokens; `Mailer#sign_in` sends plain text only with no user-controlled headers; `Zeitwerk::Loader.eager_load_all` passes cleanly. One minor nit: `views/passwordless/sessions/new.html.erb` uses `data: { turbo: 'false' }` (string) vs `false` (boolean) in `show.html.erb`. | No action needed |

---

## What Was Fixed (by Commit)

Branch: `checkup/modernize-security` (branched from `master` at `5bed5df`).

1. **`c0deb76` — Use constant-time token comparison and atomic claim!**
   - `app/models/passwordless/session.rb`: Switched `Session#authenticate` to `ActiveSupport::SecurityUtils.secure_compare` (with blank guards). Replaced check-then-touch in `Session#claim!` with an atomic conditional update (`where(id: id, claimed_at: nil).update_all(claimed_at: Time.current)`), raising `TokenAlreadyClaimedError` when 0 rows are updated.
   - `test/models/passwordless/session_test.rb`: Added tests for `nil`/empty token authentication and concurrent/stale-reference `claim!` detection.

2. **`33b7662` — Harden destination_path redirect validation**
   - `app/controllers/passwordless/sessions_controller.rb`: Rewrote `passwordless_query_redirect_path` to only allow relative paths starting with a single `/` (rejecting `//evil.com`, `///evil.com`, `javascript:`, `data:`, opaque `https:evil.com`, and scheme-less relative strings) or absolute `http`/`https` URLs matching both `request.host` and `request.port`.
   - `test/controllers/passwordless/sessions_controller_test.rb`: Added regression tests for safe relative paths, same-origin URLs, and 8 unsafe redirect payloads.

3. **`53a77d1` — Check session timeout before claiming token in sign_in**
   - `lib/passwordless/controller_helpers.rb`: Moved `raise SessionTimedOutError if passwordless_session.timed_out?` ahead of `passwordless_session.claim!`.
   - `test/controllers/passwordless/sessions_controller_test.rb`: Asserted timed-out sessions are not marked claimed.

4. **`ff93c37` — Harden email lookup, nil param handling, and MissingEmailFieldError**
   - `app/controllers/passwordless/sessions_controller.rb`: Quoted `email_field` with `connection.quote_column_name` in `find_authenticatable`; made `normalized_email_param` nil-safe (`.to_s`); used `email_field => normalized_email_param` in `handle_resource_not_found` for paranoid mode with custom email columns; fixed `MissingEmailFieldError` → `Errors::MissingEmailFieldError` (and removed deprecated `.strip_heredoc` on `<<~MSG`).
   - `test/controllers/passwordless/sessions_controller_test.rb`: Added test for missing email param returning 404 instead of 500.

5. **`659e34e` — Handle nil token safely in brute-force slowdown and digest**
   - `app/controllers/passwordless/sessions_controller.rb`, `lib/passwordless/token_digest.rb`: Coerced token to string (`.to_s`) before passing to `BCrypt::Password.create` and `OpenSSL::HMAC.hexdigest` so a missing `token` parameter returns `403 Forbidden` instead of raising `500`.
   - `test/controllers/passwordless/sessions_controller_test.rb`: Added regression test with `combat_brute_force_attacks: true` and missing token param.

6. **`d9391f0` — Remove Rails 8.2 and SimpleCov deprecation warnings**
   - `Rakefile`: Removed `load("rails/tasks/statistics.rake")`.
   - `test/test_helper.rb`: Used `SimpleCov.skip` when available, falling back to `add_filter` for older SimpleCov versions.

7. **`321e4a2` — Add gem metadata and require RubyGems MFA in gemspec**
   - `passwordless.gemspec`: Added `source_code_uri`, `changelog_uri`, `bug_tracker_uri`, and `rubygems_mfa_required: "true"`.

---

## Recommendations Not Acted On

These items involve breaking changes, schema migrations, or API/product trade-offs and should be planned deliberately (e.g., for `v2.0` or a dedicated minor release):

| Item | Effort | Risk | Recommendation |
|------|--------|------|----------------|
| **Two-step magic-link confirmation (stop mutating on `GET`)** | Medium | High (UX / breaking) | Change `GET /:resource/sign_in/:id/:token` to render a confirmation page (or auto-submitting form / button) that `POST`/`PATCH`es to consume the token. Prevents email link scanners from burning single-use tokens. |
| **Drop `GET` on sign-out** | Low | Medium (breaking) | Change `match "#{at}/sign_out", via: %i[get delete]` to `delete` only (or make `GET` opt-in). Eliminates cross-site logout CSRF via `<img>` / prefetching. |
| **Rate limiting & attempt cap instead of BCrypt sleep** | Medium | Medium (schema / config) | Add an attempt counter (e.g., max 5 failed guesses per session before invalidating) and document/integrate Rails 8's built-in `rate_limit` (or `Rack::Attack`) on `create`, `update`, and `confirm`. Consider deprecating `combat_brute_force_attacks`'s `BCrypt::Password.create` thread-blocking delay, or at minimum documenting its thread-exhaustion risk. |
| **Increase default token entropy for magic links** | Low–Medium | Medium (UX) | Keep 6-char codes only if paired with a strict per-session attempt limit (e.g. 5 attempts), or separate the short typed OTP from a high-entropy URL token (e.g. `SecureRandom.urlsafe_base64(24)`). |
| **Tighten `reset_session` preservation in `sign_in`** | Low | Medium (breaking for some host apps) | Instead of copying the entire `old_session` hash across `reset_session`, preserve only an allowlist (Passwordless's redirect key and Rails `flash`), or make preserved keys configurable. |
| **Fix `paranoid` mode timing & DB bloat** | Medium | Low–Medium | In `paranoid: true` mode, do not persist a `Passwordless::Session` row for non-existent users (redirect to a synthetic/generic confirmation view or use a dummy UUID without writing to DB), and recommend `deliver_later` in `after_session_save` to eliminate the SMTP timing oracle. |
| **Add DB index on `token_digest` + session pruning** | Low | Low (migration) | Add a migration/documentation for indexing `token_digest` (and `expires_at`) and provide a rake task or scope (e.g. `Passwordless::Session.expired.delete_all`) for periodic cleanup. |
| **Raise Ruby & Rails minimum versions** | Low | Medium (breaking for legacy users) | Currently maintained Ruby versions are 3.2+ (3.0 EOL Mar 2024, 3.1 EOL Mar 2025) and maintained Rails versions are 7.2+ / 8.0+ / 8.1+ (6.1, 7.0, 7.1 are EOL). Bump `required_ruby_version >= 3.2` and `rails >= 7.1` (or `7.2`) in the next minor/major release. |
| **Modernize CI matrix & pin GitHub Actions** | Low | Low | Update `.github/workflows/ci.yml` to add `permissions: contents: read`, pin `actions/checkout` and `ruby/setup-ruby` to full commit SHAs (Dependabot already updates them weekly), drop EOL Ruby 3.0/3.1 and Rails 6.1/7.0, and add Rails 7.2, Rails 8.0/8.1, and Ruby 4.0. Remove deprecated `codecov` gem from `Gemfile`. |
| **Add linting/formatting & update `CHANGELOG.md`** | Low | Low | Add `standard` or `rubocop-rails-omakase` to CI (removing orphan `.rubyfmtignore`), and add an `## Unreleased` section to `CHANGELOG.md` covering the commits since `v1.8.1`. |
| **Secret key rotation & `default_from_address` guard** | Low | Low | Support `ActiveSupport::MessageVerifier`-style key rotation or a configurable secret in `TokenDigest`, and warn (or raise in production) if `default_from_address` is still `"CHANGE_ME@example.com"`. |

---

## Test Status Before and After

| Check | Before (`master` @ `5bed5df`) | After (`checkup/modernize-security` @ `321e4a2`) |
|-------|-------------------------------|--------------------------------------------------|
| `bundle exec rake` | **70 runs, 202 assertions, 0 failures, 0 errors, 0 skips** (3 deprecation warnings: `statistics.rake` ×2, `SimpleCov.add_filter` ×1) | **76 runs, 250 assertions, 0 failures, 0 errors, 0 skips** (0 deprecation warnings) |
| Line coverage (SimpleCov) | 176 / 215 (81.86%) | 187 / 225 (83.11%) |
| `Zeitwerk::Loader.eager_load_all` | Pass | Pass |
| `bundle outdated` | `codecov` `0.2.12` (latest `0.6.0`, deprecated), `marcel` `1.2.1` (latest `2.1.0`) | Unchanged (no `Gemfile.lock` committed) |
| `brakeman` / `bundler-audit` | Not installed in environment | Not installed in environment |
