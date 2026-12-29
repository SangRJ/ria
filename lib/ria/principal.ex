defmodule Ria.Principal do
  @moduledoc """
  The signed-in user as Ria sees them, built by the host from its live
  session on every question (`c:Ria.Host.principal/1`).

  Everything here except `:manages` and `:private` may go into a prompt, so
  it holds no email, full name or business records: only what the answer
  needs.

    * `:audience`: `:tenant` or `:platform`; only articles for this audience
      are used.
    * `:roles`: role names, for example `["Store Keeper"]`.
    * `:branch`: the branch the user is working in, or `nil`.
    * `:branches`: other branches they can switch to.
    * `:modules`: the modules switched on for their company.
    * `:access`: their access in plain words, a line per area, for example
      `"Inventory: view and create in Lusaka"`.
    * `:locale`: the language to answer in.
    * `:manages`: what the person looks after in Ria itself, from its
      settings in the drawer or the HTTP API (see `areas/0`). Empty, the
      default, for everyone who only asks questions. Ria checks it on every
      action, so taking a right away takes effect at once.
    * `:private`: whatever the host needs to answer `c:Ria.Host.access/2`
      and to store turns (its scope, say). Never put in a prompt.
  """

  @areas [:settings, :articles, :insights, :security, :support]

  defstruct audience: :tenant,
            roles: [],
            branch: nil,
            branches: [],
            modules: [],
            access: [],
            locale: "en",
            manages: [],
            private: %{}

  @typedoc """
  A part of Ria a person may look after:

    * `:settings`: how Ria answers (help articles, an AI or both) and the
      AI connection, its key included;
    * `:articles`: writing, editing and removing help articles;
    * `:insights`: what people asked that the help couldn't answer, and the
      answers they found unhelpful;
    * `:security`: what `Ria.Guard` does about misuse, the lockout, and
      the log of blocked and flagged questions and of changes to Ria;
    * `:support`: answering conversations people start with a person
      (`Ria.Chat`).
  """
  @type area :: :settings | :articles | :insights | :security | :support

  @type t :: %__MODULE__{
          audience: Ria.Article.audience(),
          roles: [String.t()],
          branch: String.t() | nil,
          branches: [String.t()],
          modules: [String.t()],
          access: [String.t()],
          locale: String.t(),
          manages: [area()],
          private: term()
        }

  @doc """
  Every area a person may look after, in the order screens show them.

      iex> Ria.Principal.areas()
      [:settings, :articles, :insights, :security, :support]
  """
  @spec areas() :: [area()]
  def areas, do: @areas

  @doc """
  The person a signed token's claims describe (`Ria.Token`), for a host
  whose `c:Ria.Host.principal/1` gets them as its scope. It reads these
  claims, all optional, and keeps every claim in `:private` for the host's
  `c:Ria.Host.access/2` (its permissions, say):

    * `"audience"`: `"tenant"` (default) or `"platform"`; not JWT's `"aud"`.
    * `"roles"`, `"branches"`, `"modules"`, `"access"`: lists of strings.
    * `"branch"`, `"locale"`: strings.
    * `"manages"`: the areas of Ria the person looks after, as strings
      (`areas/0`); others are left out.

  The system that signs the token vouches for them: what isn't the right
  type is left out, never guessed.

      iex> claims = %{"sub" => "u-7", "roles" => ["Store Keeper"], "modules" => ["stock"], "manages" => ["articles", "everything"]}
      iex> principal = Ria.Principal.from_claims(claims)
      iex> {principal.roles, principal.modules, principal.manages, principal.private["sub"]}
      {["Store Keeper"], ["stock"], [:articles], "u-7"}
  """
  @spec from_claims(map()) :: t()
  def from_claims(claims) when is_map(claims) do
    %__MODULE__{
      audience: if(claims["audience"] == "platform", do: :platform, else: :tenant),
      roles: strings(claims["roles"]),
      branch: string(claims["branch"]),
      branches: strings(claims["branches"]),
      modules: strings(claims["modules"]),
      access: strings(claims["access"]),
      locale: string(claims["locale"]) || "en",
      manages: Enum.filter(@areas, &(Atom.to_string(&1) in strings(claims["manages"]))),
      private: claims
    }
  end

  defp strings(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp strings(_other), do: []

  defp string(value) when is_binary(value) and value != "", do: value
  defp string(_other), do: nil

  @doc """
  Whether the person looks after `area`.

      iex> Ria.Principal.manages?(%Ria.Principal{manages: [:articles]}, :articles)
      true
      iex> Ria.Principal.manages?(%Ria.Principal{}, :settings)
      false
  """
  @spec manages?(t(), area()) :: boolean()
  def manages?(%__MODULE__{manages: manages}, area) when is_list(manages), do: area in manages
  def manages?(%__MODULE__{}, _area), do: false
end
