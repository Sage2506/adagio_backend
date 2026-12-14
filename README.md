# Adagio Backend

## Project description

Adagio Backend is an API-only service for the Adagio backoffice. It provides the
REST API used to manage students and guardians, classes and attendance, plans
and subscriptions, payments and orders, products, and staff users. API routes
are namespaced under `/api/v1`. User authentication is integrated with AWS
Cognito.

## Tech stack

- Ruby 3.4.2 and Rails 8.1.3.1
- PostgreSQL and Puma
- AWS Cognito for authentication; JWTs are verified against Cognito JWKS
- Solid Queue, Solid Cache, and Solid Cable for background jobs, caching, and
  Action Cable
- Pagy and Ransack for pagination and filtering
- Minitest, RuboCop, and Brakeman for tests, style, and security analysis
- Docker and Kamal configuration for production deployment

## Run locally

### Requirements

- Ruby 3.4.2 (see `.ruby-version`)
- Bundler
- PostgreSQL running locally, with permission to create databases
- The appropriate Rails credentials encryption key
- AWS Cognito credentials for login and protected API requests

### Setup and start

1. Install Ruby 3.4.2 and start PostgreSQL.
2. From the project root, install the gems:

   ```bash
   bundle install
   ```

3. Make the appropriate Rails credentials key available. See
   [Rails credentials setup](#rails-credentials-setup) for transferring the
   existing development or production key to another computer or server.
4. Check that the encrypted Rails credentials include these AWS settings:

   ```yaml
   aws:
     region: YOUR_AWS_REGION
     access_key_id: YOUR_AWS_ACCESS_KEY_ID
     secret_access_key: YOUR_AWS_SECRET_ACCESS_KEY
     cognito_client_id: YOUR_COGNITO_CLIENT_ID
     cognito_client_secret: YOUR_COGNITO_CLIENT_SECRET
     cognito_user_pool_id: YOUR_COGNITO_USER_POOL_ID
   ```

   To edit credentials locally, run `bin/rails credentials:edit` with your
   editor configured as described below. Never commit plaintext credentials.
5. Create or update the development database:

   ```bash
   bin/rails db:prepare
   ```

   The database is named `adagio_backend_development` and uses the local
   PostgreSQL defaults in `config/database.yml`.
6. Start the API:

   ```bash
   bin/rails server
   ```

   The server listens on `http://localhost:3000` by default. Alternatively,
   `bin/setup` installs dependencies, prepares the database, and starts the
   development server. Use `bin/setup --skip-server` to prepare everything
   without starting the server.
7. Check that Rails is responding:

   ```bash
   curl --fail http://localhost:3000/up
   ```

   A successful health check returns HTTP 200. A valid Cognito user and working
   AWS credentials are needed to test login and protected endpoints.

   ### Permissions rollout

   The permissions migration converts legacy receptionist (2) and teacher (3)
   roles to user (0), creates a starter catalog, and grants its active entries to
   existing admins (1). The role conversion is irreversible. Review the affected
   accounts and back up the database before deploying. Super-admins do not receive
   automatic grants, and permissions created later must be granted manually.

   After migration, an operator must bootstrap an existing Cognito-linked user as
   the first super-admin and grant its management actions. In a Rails console for
   the intended environment, replace the example email and run. This also creates
   the three management entries if a new database was loaded from `schema.rb`
   rather than migrated; schema loads do not include migration data:

   ```ruby
   User.transaction do
     user = User.find_by!(email: "admin@example.com")
     user.update_column(:role, User.roles.fetch("super_admin"))
     {
       "manage_other_users_permissions" => "Manage user permissions",
       "create_permission" => "Create permission",
       "deactivate_permission" => "Deactivate permission"
     }.each do |key, name|
       permission = Permission.find_or_create_by!(key: key) do |record|
         record.name = name
         record.category = "users"
       end
       raise "#{key} is inactive" unless permission.is_active?
       UserPermission.find_or_initialize_by(user: user, permission: permission).update!(granted: true)
     end
   end
   ```

   On a schema-loaded database, add any other starter actions through the UI.

   Keep another authorized super-admin or an operational recovery procedure
   available: a super-admin can revoke their own management permissions. User
   create, update, and delete endpoints now require authentication, which may
   break existing unauthenticated clients. Local users must exist with emails
   matching their Cognito identities.

   The starter action keys do not automatically protect existing business
   endpoints. To enforce a new action, create its permission in the UI, add
   `authorize_permission! "key", only: :action` to a controller inheriting
   `Api::V1::ApiController` (or including `Authorizable`), and use
   `usePermission("key")` in the frontend.

### Rails credentials setup

The encrypted `config/credentials.yml.enc` is tracked in Git, but its keys are
not. On an existing working installation, keys may be stored in
`config/credentials/development.key` and `config/credentials/production.key`
instead of `config/master.key`. Obtain the key for the target environment
through an approved secret-sharing channel; do not generate a new key to
decrypt existing credentials.

To transfer a key directly over SSH, run this from the backend directory on
the trusted source computer, replacing `user@server` and the remote project
path as needed:

```bash
ssh user@server 'cd ~/programming/adagio_backend && mkdir -p config/credentials && umask 077 && set -C && cat > config/credentials/production.key' \
  < config/credentials/production.key
```

For development, substitute `development.key` in both paths. Transfer only
the keys needed on the destination. The command creates a private key file and
refuses to overwrite an existing one. Never commit keys or plaintext
credentials, paste them into chat, or put their values in shell commands.

Rails uses `RAILS_MASTER_KEY` when set; otherwise, it uses
`config/credentials/<environment>.key` if present, falling back to
`config/master.key`. The key must match the encrypted credentials file selected
for that environment. Rails uses `config/credentials/<environment>.yml.enc`
if present, otherwise `config/credentials.yml.enc`.

To edit the existing credentials in development or production:

```bash
RAILS_ENV=development EDITOR=nano bin/rails credentials:edit
RAILS_ENV=production EDITOR=nano bin/rails credentials:edit
```

Run only the command for the desired environment. On macOS, you can use
`VISUAL="code --wait"` instead of `EDITOR=nano`. Avoid adding `--environment`
when you intend to edit the existing shared `config/credentials.yml.enc`;
that option targets an environment-specific credentials file.

If Rails reports that it cannot decrypt the file, check that the source and
destination have the same encrypted file and the matching key. Also check
whether `RAILS_MASTER_KEY` is set and overrides the key file:

```bash
[ -n "$RAILS_MASTER_KEY" ] && echo "RAILS_MASTER_KEY is set"
```

Do not print the key. If the variable is incorrect and the correct key file is
present, unset it for the current shell before retrying. Ensure the running
application's production environment also has the correct key; changing the
current shell does not change the service's environment.

### Common development commands

```bash
bin/rails db:prepare
bin/rails test
bin/rubocop
bin/brakeman
bin/rails log:clear tmp:clear
```

If database setup fails, confirm PostgreSQL is running and that your local
PostgreSQL role can create the database specified in `config/database.yml`.

## Operational checklist

Run this checklist in order:

- [ ] Application boots with no errors
- [ ] `bin/rails db:prepare` succeeds
- [ ] `GET /up` returns 200
- [ ] Can authenticate via `POST /api/v1/auth/login`
- [ ] Can call a protected endpoint after logging in with Cognito
- [ ] `bin/rails test` runs
- [ ] `bin/rubocop` runs

If any item fails, use the troubleshooting section below.

## Project map

- `app/controllers/api/v1`: REST endpoints
- `app/models`: domain models and associations
- `app/services`: service objects and external integrations (Cognito)
- `app/controllers/concerns/authenticable.rb`: token guard logic
- `config/routes.rb`: API routes and custom actions
- `db/schema.rb`: current database shape

## API conventions

### Authentication

- Public endpoint: `POST /api/v1/auth/login`
- Protected endpoints authenticate using the HTTP-only JWT cookie set at login.

Token verification uses Cognito JWKS via the `CognitoAuth` service.

Administrators with `manage_other_users_permissions` can create accounts,
reset passwords, and reconcile Cognito users missing local records. New
accounts have no permissions. Cognito sends the temporary password in its
invitation email; its invitation template must include the password placeholder.
The user must change that password on first login. `AdminResetUserPassword`
requires self-service account recovery enabled in the user pool; it emails a
reset code that the user enters through the login page's forgot-password flow.
Recovery also requires a verified recovery destination and user-pool settings
that select email if codes must be sent by email. This application does not
verify or mark user contact attributes as verified.
If rollback after a failed local insert fails, check the Cognito orphans list.

Public password endpoints are `POST /api/v1/auth/complete_new_password`,
`POST /api/v1/auth/forgot_password`, and `POST /api/v1/auth/confirm_forgot_password`.
User management adds `GET /api/v1/users/paginated`, `POST /api/v1/users/:id/reset_password`,
`GET /api/v1/users/cognito_orphans`, and `POST /api/v1/users/reconcile`.

### Pagination and filtering

Several resources support:

- `Pagy` pagination (response includes `links` and `pages`)
- `Ransack` filters using `q[...]` query params

`GET /api/v1/movements` combines payments, additional incomes, and expenses.
It sorts by transaction date descending (using the creation date when the
transaction date is missing), then creation time and type/id to break ties.
It returns the usual paginated `data`, `links`, `pages`, and `total` fields.
Use `?export=excel` to download all movements in the same order; expense
amounts are negative in the spreadsheet and income amounts are positive.
The response includes available `categories`. Use `?category=mensualidad` for
movements with no category, or `?category=<category>` for a named category.
The category filter also applies to Excel exports.

### CORS

CORS is configured in `config/initializers/cors.rb`.
Allowed origins include local frontend hosts (for example port `5173`) and the
production frontend origin.

## Main resources

Available under `/api/v1`:

- `alumns` (includes `PUT /alumns/:id/associate`, `GET /alumns/birthdays_by_month`)
- `guardians` (includes `PUT /guardians/:id/associate`)
- `assistances`, `classrooms`, `disciplines`, `lessons`
- `plans`, `plan_disciplines`, `products`
- `subscriptions` (includes `PUT /subscriptions/:id/rehabilitate`)
- `payments`, `subscription_payments`
- `orders`
- `users`, `user_disciplines`

## Data domains

Core tables:

- `alumns`, `guardians`, `alumn_guardians`
- `plans`, `disciplines`, `plan_disciplines`
- `lessons`, `assistances`, `classrooms`
- `subscriptions`, `payments`, `subscription_payments`
- `orders`, `order_products`, `order_payments`
- `users`, `user_disciplines`

## Deployment notes

- The provided `Dockerfile` targets production usage.
- This repository includes `kamal` for deployment strategy.
- Production uses Solid Queue, Solid Cache, and Solid Cable configuration.

## Troubleshooting

### Authentication errors

- Verify AWS and Cognito values in Rails credentials
- Confirm the user and token belong to the configured Cognito user pool/client
- For protected routes, log in through the API so the JWT cookie is set

### Database boot errors

- Ensure PostgreSQL is up
- Run `bin/rails db:prepare`
- Check local DB name/permissions in `config/database.yml`

### CORS blocked requests

- Confirm frontend origin is allowed in `config/initializers/cors.rb`
- Confirm frontend base URL targets this backend correctly

## Frontend integration

The React backoffice consumes this API via `VITE_API_BASE_URL`.
Use a base URL that points to this service and `/api/v1` routes.
