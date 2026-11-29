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
- **Restoring 1.x behavior:** If you prefer immediate sign-in on `GET` despite the email-scanner trade-off, set:

```ruby
Passwordless.configure do |config|
  config.confirm_on_get = true
end
```

## Sign-out requires `DELETE` (no longer `GET`)

In 1.x, `/:resource/sign_out` matched both `GET` and `DELETE`. Allowing `GET` sign-out exposes users to trivial cross-site logout CSRF (for example, `<img src="https://yourapp.com/users/sign_out">`) and accidental logouts from browser prefetching.

In 2.0, `passwordless_for` maps sign-out to `DELETE` only by default.

- **Update your links:** Use `button_to` (recommended) or Turbo's `link_to`:

```erb
<%= button_to "Sign out", users_sign_out_path, method: :delete %>
<%# or with Turbo: %>
<%= link_to "Sign out", users_sign_out_path, data: { turbo_method: :delete } %>
```

- **Restoring 1.x behavior:** Pass `sign_out_via: %i[get delete]` to `passwordless_for`:

```ruby
passwordless_for :users, sign_out_via: %i[get delete]
```
