# Other languages

Ria is an Elixir library. A system written in Python, JavaScript, PHP, Ruby,
Go, C# or Java runs it as a small service beside it and talks to it over
HTTP ([the HTTP API](http-api.md)):

```text
the person's browser ──question + token──▶ Ria service (Elixir) ──▶ AI provider (optional)
        ▲                                        ▲
        │ a token for the signed-in person       │ the same secret
your system's backend ───────────────────────────┘
```

1. Your backend signs a short-lived token for the signed-in person: who
   they are, what they may do, and which parts of Ria they look after.
2. Your pages send it with each request to the Ria service
   (`ria-client.js` does this, and fetches a new token when one runs out).
3. The service checks the token, answers from your help articles, and calls
   an AI if its settings say so. It never needs your database.

## 1. The service

A Mix project with Ria, Plug and a web server:

```sh
mix new ria_service --sup
```

```elixir
# mix.exs
defp deps do
  [
    {:ria, "~> 0.3"},
    {:plug, "~> 1.16"},
    {:bandit, "~> 1.5"}
  ]
end
```

```elixir
# lib/ria_service/application.ex, in start/2
children = [{Bandit, plug: RiaService.Router, port: 4100}]
```

```elixir
# lib/ria_service/router.ex
defmodule RiaService.Router do
  use Plug.Router

  plug :match
  plug :dispatch

  forward "/ria/api",
    to: Ria.Plug,
    init_opts: [
      host: RiaService.Host,
      token: {RiaService, :token_secret, []},
      # The sites whose pages call the service from a browser.
      origins: ["https://erp.example.com"]
    ]

  match _, do: send_resp(conn, 404, "")
end
```

```elixir
# lib/ria_service.ex
defmodule RiaService do
  # At least 32 random bytes, shared with your system's backend only.
  def token_secret, do: System.fetch_env!("RIA_TOKEN_SECRET")
end
```

The host tells Ria about your system. Its scope is the token's claims:

```elixir
# lib/ria_service/host.ex
defmodule RiaService.Host do
  @behaviour Ria.Host

  @impl true
  def profile do
    {:ok, profile} =
      Ria.Profile.new(
        system_name: "Acme ERP",
        description: "Acme's ERP: sales, stock and accounts.",
        support: "Ask your Acme administrator."
      )

    profile
  end

  @impl true
  def knowledge, do: RiaService.Knowledge

  @impl true
  def principal(claims), do: Ria.Principal.from_claims(claims)

  # An article lists the permissions, any one of which allows what it
  # describes; the token's "permissions" claim says which the person has.
  @impl true
  def access(%Ria.Principal{private: claims}, %Ria.Article{requires: requires}) do
    permissions = Map.get(claims, "permissions", [])

    if requires == [] or Enum.any?(requires, &(&1 in permissions)),
      do: :ok,
      else: {:denied, {:missing, requires, []}}
  end

  # The pages the person can open, so answers link only to those.
  @impl true
  def pages(_principal) do
    [%Ria.Page{path: "/stock/adjustments", label: "Adjustments", section: "Stock"}]
  end

  @impl true
  def store_turn(_principal, _turn), do: :ok
end
```

```elixir
# lib/ria_service/knowledge.ex: one Markdown file per task, page or concept
defmodule RiaService.Knowledge do
  use Ria.Knowledge, from: "priv/articles"
end
```

That answers from the articles alone. For an AI, add `c:Ria.Host.model/1`,
or keep Ria's settings (`c:Ria.Host.settings/1` and
`c:Ria.Host.put_settings/2`) so the people who look after Ria choose the
provider, model and key themselves. `Ria.Host` lists every optional part:
articles written in the drawer, insights, security events and conversations
with a person. `Ria.Ecto` has the columns and queries if the service keeps
them in a database.

## 2. Tokens

A token is a JSON Web Token signed with HMAC SHA-256 (`HS256`), with an
`exp` a few minutes ahead. `Ria.Principal.from_claims/1` reads:

| Claim | What it is |
|---|---|
| `sub` | The person's id in your system (any string) |
| `roles` | Role names, such as `["Store Keeper"]` |
| `access` | What they may do, in plain words, a line per area: `["Stock: view and adjust in Lusaka"]` |
| `branch`, `branches` | The branch they work in, and others they may switch to |
| `modules` | The modules their company has |
| `locale` | The language to answer in (default `"en"`) |
| `audience` | `"tenant"` (default) or `"platform"`, for your own staff |
| `manages` | The parts of Ria they look after: `settings`, `articles`, `insights`, `security`, `support` |

Every claim, these and your own (such as `permissions` above), reaches the
host in the principal's `:private`. Roles, access, branches and modules may
go into the AI's prompt, so leave out e-mail addresses, names and records.

Your backend serves a fresh token to the signed-in person, for example at
`GET /ria-token`:

**Python** ([PyJWT](https://pyjwt.readthedocs.io/))

```python
import datetime, os
import jwt

def ria_token(user):
    claims = {
        "sub": str(user.id),
        "roles": user.role_names,
        "permissions": user.permission_codes,
        "manages": user.ria_areas,
        "exp": datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=10),
    }
    return jwt.encode(claims, os.environ["RIA_TOKEN_SECRET"], algorithm="HS256")
```

**JavaScript** ([jsonwebtoken](https://github.com/auth0/node-jsonwebtoken))

```js
import jwt from "jsonwebtoken";

export function riaToken(user) {
  const claims = { sub: String(user.id), roles: user.roles, permissions: user.permissions, manages: user.riaAreas };
  return jwt.sign(claims, process.env.RIA_TOKEN_SECRET, { algorithm: "HS256", expiresIn: "10m" });
}
```

**PHP** ([firebase/php-jwt](https://github.com/firebase/php-jwt))

```php
use Firebase\JWT\JWT;

function ria_token(User $user): string
{
    return JWT::encode([
        'sub' => (string) $user->id,
        'roles' => $user->roleNames(),
        'permissions' => $user->permissionCodes(),
        'manages' => $user->riaAreas(),
        'exp' => time() + 600,
    ], getenv('RIA_TOKEN_SECRET'), 'HS256');
}
```

**Ruby** ([jwt](https://github.com/jwt/ruby-jwt))

```ruby
require "jwt"

def ria_token(user)
  claims = {
    sub: user.id.to_s, roles: user.role_names, permissions: user.permission_codes,
    manages: user.ria_areas, exp: Time.now.to_i + 600
  }
  JWT.encode(claims, ENV.fetch("RIA_TOKEN_SECRET"), "HS256")
end
```

**Go** ([golang-jwt](https://github.com/golang-jwt/jwt))

```go
func RiaToken(u User) (string, error) {
	claims := jwt.MapClaims{
		"sub":         u.ID,
		"roles":       u.Roles,
		"permissions": u.Permissions,
		"manages":     u.RiaAreas,
		"exp":         time.Now().Add(10 * time.Minute).Unix(),
	}
	secret := []byte(os.Getenv("RIA_TOKEN_SECRET"))
	return jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString(secret)
}
```

**C#** ([Microsoft.IdentityModel.JsonWebTokens](https://www.nuget.org/packages/Microsoft.IdentityModel.JsonWebTokens))

```csharp
string RiaToken(User user)
{
    var secret = Encoding.UTF8.GetBytes(Environment.GetEnvironmentVariable("RIA_TOKEN_SECRET")!);

    return new JsonWebTokenHandler().CreateToken(new SecurityTokenDescriptor
    {
        Claims = new Dictionary<string, object>
        {
            ["sub"] = user.Id.ToString(),
            ["roles"] = user.Roles,
            ["permissions"] = user.Permissions,
            ["manages"] = user.RiaAreas,
        },
        Expires = DateTime.UtcNow.AddMinutes(10),
        SigningCredentials = new SigningCredentials(new SymmetricSecurityKey(secret), SecurityAlgorithms.HmacSha256),
    });
}
```

**Java** ([JJWT](https://github.com/jwtk/jjwt))

```java
String riaToken(User user) {
    var key = Keys.hmacShaKeyFor(System.getenv("RIA_TOKEN_SECRET").getBytes(StandardCharsets.UTF_8));

    return Jwts.builder()
        .subject(user.getId().toString())
        .claim("roles", user.getRoles())
        .claim("permissions", user.getPermissions())
        .claim("manages", user.getRiaAreas())
        .expiration(Date.from(Instant.now().plusSeconds(600)))
        .signWith(key, Jwts.SIG.HS256)
        .compact();
}
```

Name `HS256` as these do: Ria refuses any other algorithm, and some
libraries pick a stronger one by themselves for a long secret.

## 3. Your pages

Copy `priv/static/ria-client.js` into your frontend (one file, no
dependencies) and point it at the service:

```js
import { RiaClient } from "./ria-client.js";

const ria = new RiaClient({
  url: "https://ria.example.com/ria/api",
  // Called for the first request, and again when a token runs out.
  token: async () => (await fetch("/ria-token", { credentials: "same-origin" })).text(),
});

const talk = ria.conversation();
const { answer } = await talk.ask(question, {
  page: location.pathname,
  onPiece: (text) => { box.textContent += text; },
});
box.innerHTML = answer.html; // checked and escaped by Ria
```

From a backend, or a mobile app, any HTTP client works:

```sh
curl https://ria.example.com/ria/api/ask \
  -H "authorization: Bearer $TOKEN" \
  -H "content-type: application/json" \
  -d '{"question": "How do I write off damaged stock?", "page": "/stock/adjustments"}'
```

`priv/openapi.json` describes every request: generators such as
openapi-generator, openapi-typescript or oapi-codegen make a typed client
from it.
