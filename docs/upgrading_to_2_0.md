# Upgrading to Passwordless 2.0

Passwordless 2.0 focuses on secure-by-default authentication, email scanner resilience, and modern Ruby/Rails support. This guide covers every breaking change and how to migrate from 1.x.

## Minimum Ruby and Rails versions

Passwordless 2.0 requires:

- **Ruby >= 3.2** (drops EOL Ruby 3.0 and 3.1)
- **Rails >= 7.2** (drops EOL Rails 6.1, 7.0, and 7.1)

Ensure your app is running at least Ruby 3.2 and Rails 7.2 before upgrading.

## Two-step magic-link confirmation (`GET` no longer signs in)

In 1.x, visiting a magic link (`GET /:resource/sign_in/:id/:token`) immediately claimed the token and signed the user in. Email link scanners and prefetchers (Microsoft Defender Safe Links, Mimecast, Proofpoint, Slack/Teams link unfurlers) perform `GET` requests on links in emails, burning single-use tokens before the user ever clicks them.

In 2.0, `GET /:resource/sign_in/:id/:token` renders a confirmation page (`app/views/passwordless/sessions/confirm.html.erb`) with a button that submits `PATCH /:resource/sign_in/:id` to complete sign-in.

- **Customizing the view:** Run `bin/rails generate passwordless:views` (or add `app/views/passwordless/sessions/confirm.html.erb`) to style the confirmation button.
- If you truly need immediate `GET` sign-in despite the email-scanner and login-CSRF risks, subclass `Passwordless::SessionsController` and override `#confirm`.

## Sign-out requires `DELETE` (no longer `GET`)

In 1.x, `/:resource/sign_out` matched both `GET` and `DELETE`. Allowing `GET` sign-out exposes users to trivial cross-site logout CSRF (for example, `<img src="https://yourapp.com/users/sign_out">`) and accidental logouts from browser prefetching.

In 2.0, `passwordless_for` maps sign-out to `DELETE` only.

- **Update your links:** Use `button_to` (recommended) or Turbo's `link_to`:

```erb
<%= button_to "Sign out", users_sign_out_path, method: :delete %>
<%# or with Turbo: %>
<%= link_to "Sign out", users_sign_out_path, data: { turbo_method: :delete } %>
```

## Single-use tokens are always enforced (`restrict_token_reuse` removed)

`config.restrict_token_reuse` has been removed; magic links and tokens are always single-use. Remove `config.restrict_token_reuse` from `config/initializers/passwordless.rb` if set.

## Async email delivery by default (`deliver_later`)

The default `config.after_session_save` now calls `Passwordless::Mailer.sign_in(session, session.token).deliver_later` instead of `deliver_now`. This avoids blocking web requests on SMTP and eliminates the synchronous delivery timing oracle in `paranoid` mode.

- **Tests:** Wrap assertions that expect emails to be delivered with `assert_emails` / `perform_enqueued_jobs`.
- **Synchronous delivery:** If you prefer `deliver_now`, override `config.after_session_save` in `config/initializers/passwordless.rb`:

```ruby
Passwordless.configure do |config|
  config.after_session_save = lambda do |session, _request|
    Passwordless::Mailer.sign_in(session, session.token).deliver_now
  end
end
```

## Per-session attempt cap, database indexes, and removal of `combat_brute_force_attacks`

In 1.x, `combat_brute_force_attacks` ran `BCrypt::Password.create` synchronously on every confirmation attempt, which blocked Puma threads (creating a CPU DoS vector) without capping the number of guesses against a session.

In 2.0:

- `combat_brute_force_attacks` and the `bcrypt` runtime dependency have been removed.
- Each `Passwordless::Session` now tracks `failed_attempts` and locks out after `config.max_token_attempts` failed guesses (default: `5`; set to `nil` to disable).
- Indexes on `token_digest` and `expires_at` have been added, along with `Passwordless::Session.expired` and `Passwordless::Session.prune` for cleaning up old rows.
- For IP/email throttling on `POST /sign_in`, use Rails 8's built-in `rate_limit` in a custom `SessionsController` (or `Rack::Attack`).

**Migration required:**

```sh
$ bin/rails passwordless_engine:install:migrations
$ bin/rails db:migrate
```

Remove `config.combat_brute_force_attacks` from `config/initializers/passwordless.rb` if you had set it.

## Stricter `reset_session` on sign-in

In 1.x, `sign_in` copied every key from the pre-login Rails `session` back after calling `reset_session`, which allowed arbitrary pre-authentication session state to survive login.

In 2.0, `sign_in` only preserves Passwordless's redirect location key and `flash` across `reset_session`.

- **Preserving app-specific keys (e.g. a guest cart):** Configure an explicit allowlist:

```ruby
Passwordless.configure do |config|
  config.preserve_session_keys = %w[cart_id locale]
end
```

## Stateless `paranoid` mode (no orphaned `Passwordless::Session` rows)

In 1.x, when `config.paranoid = true` and an unknown email address was submitted, Passwordless still persisted a `Passwordless::Session` row with `authenticatable_id = NULL`. Spamming sign-in requests with unknown emails could bloat the `passwordless_sessions` table.

In 2.0, `paranoid` mode redirects to a synthetic UUID confirmation page without writing to the database. Submitting any token on that page returns `403 Forbidden` with the standard "Token is invalid" message and locks out after `max_token_attempts`, matching the behavior of a real session.

## Default HTML sign-in email (multipart HTML + plain text)

In 1.x, Passwordless only shipped a plain-text email template (`sign_in.text.erb`).

In 2.0, Passwordless ships a clean, minimal HTML template (`app/views/passwordless/mailer/sign_in.html.erb`) alongside `sign_in.text.erb`, so sign-in emails are now multipart (`multipart/alternative`).

- **Existing custom mailer view (`app/views/passwordless/mailer/sign_in.text.erb`):** If your app previously ran `bin/rails generate passwordless:views` or created a local `app/views/passwordless/mailer/sign_in.text.erb`, you will **not** automatically get the bundled HTML email. Action Mailer stops template lookup at your app's view path as soon as it finds a matching template (`sign_in.text.erb`), so it sends plain text only and never falls back to the gem's `sign_in.html.erb`.
  - To use the bundled multipart HTML + plain-text email (customizing copy via `passwordless.mailer.sign_in.*` I18n keys if needed), delete `app/views/passwordless/mailer/sign_in.text.erb`.
  - To keep custom mailer views, run `bin/rails generate passwordless:views` or add `app/views/passwordless/mailer/sign_in.html.erb` alongside your `sign_in.text.erb`.
- **Tests asserting `email.body`:** Because multipart emails store their bodies on `email.text_part.body` and `email.html_part.body` (leaving `email.body` empty), update any tests that match `email.body.to_s` to check `email.text_part.body.to_s` or `email.html_part.body.to_s`.
- **Customizing the email:** Run `bin/rails generate passwordless:views` to copy both `sign_in.html.erb` and `sign_in.text.erb` into your app.
- **Plain-text only:** If you prefer plain-text-only emails, override `Passwordless::Mailer` or keep only `app/views/passwordless/mailer/sign_in.text.erb` in your app's view path.

## Removed internal classes (`Passwordless::ApplicationController`, `Passwordless::TokenDigest`)

- `Passwordless::ApplicationController` (which was unused by `SessionsController`) has been removed. Custom controllers should inherit from `Passwordless::SessionsController` or your app's `ApplicationController`.
- `Passwordless::TokenDigest` has been folded into `Passwordless.digest(token)`. The HMAC-SHA256 algorithm and key derivation from `secret_key_base` are unchanged, so existing tokens remain valid.
- `config.success_redirect_path` (when callable) is now only invoked when falling back to it (not when redirecting to a saved return location or `destination_path`). Use `config.after_session_confirm` for side effects that should always run on sign-in.
