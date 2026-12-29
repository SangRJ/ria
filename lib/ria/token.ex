defmodule Ria.Token do
  @moduledoc """
  Signed tokens saying who is asking, for the HTTP API (`Ria.Plug`) when the
  system that knows the person isn't the one running Ria: a backend in any
  language signs a token for its signed-in user, and its pages send it with
  each request, as `Authorization: Bearer <token>`.

  A token is a JSON Web Token signed with HMAC SHA-256 (`HS256`), which
  every language's JWT library makes. The claims are the host's own and
  become the scope its `c:Ria.Host.principal/1` gets
  (`Ria.Principal.from_claims/1` reads the usual ones). Ria needs only
  `exp`, when the token stops working: keep it short, minutes, and sign a
  new one as the old one runs out.

  The secret is shared by the system signing tokens and the one checking
  them, and by nobody else: at least 32 bytes, random, kept as a secret is
  kept.

      iex> secret = String.duplicate("s", 32)
      iex> token = Ria.Token.sign(%{"sub" => "user-1", "roles" => ["Store Keeper"]}, secret)
      iex> {:ok, claims} = Ria.Token.verify(token, secret)
      iex> claims["sub"]
      "user-1"
      iex> Ria.Token.verify(token, String.duplicate("x", 32))
      {:error, :invalid}

  Checking a token refuses any algorithm but `HS256` (so a token claiming
  `none` is never trusted) and any header it must understand but doesn't
  (`crit`), compares signatures in constant time, and refuses one past its
  `exp` or before its `nbf`, allowing a little clock drift (`:leeway`).
  """

  @header %{"alg" => "HS256", "typ" => "JWT"}
  @min_secret 32
  @max_size 8_192
  @default_ttl 900
  @default_leeway 30

  @type claims :: %{String.t() => term()}
  @type error :: :malformed | :invalid | :expired | :not_yet_valid

  @doc """
  A token holding `claims` (string or atom keys), signed with `secret`.
  Sets `iat` (now) and, unless the claims have one, `exp`: `:ttl` seconds
  from now (default #{@default_ttl}).
  """
  @spec sign(map(), String.t(), keyword()) :: String.t()
  def sign(claims, secret, opts \\ []) when is_map(claims) do
    check_secret!(secret)
    now = Keyword.get_lazy(opts, :now, &now/0)

    claims =
      claims
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.put("iat", now)
      |> Map.put_new("exp", now + Keyword.get(opts, :ttl, @default_ttl))

    signed = encode(@header) <> "." <> encode(claims)
    signed <> "." <> signature(signed, secret)
  end

  @doc """
  The claims of `token`, if `secret` signed it and it is in date.

  Options:

    * `:leeway`: seconds of clock drift allowed (default #{@default_leeway}).
  """
  @spec verify(String.t(), String.t(), keyword()) :: {:ok, claims()} | {:error, error()}
  def verify(token, secret, opts \\ [])

  def verify(token, secret, opts) when is_binary(token) and byte_size(token) <= @max_size do
    check_secret!(secret)

    with [header, payload, signature] <- String.split(token, "."),
         {:ok, %{"alg" => "HS256"} = fields} when not is_map_key(fields, "crit") <- decode(header),
         :ok <- check_signature(header <> "." <> payload, signature, secret),
         {:ok, %{} = claims} <- decode(payload) do
      check_time(
        claims,
        Keyword.get_lazy(opts, :now, &now/0),
        Keyword.get(opts, :leeway, @default_leeway)
      )
    else
      {:error, :invalid} -> {:error, :invalid}
      {:ok, _header_or_claims} -> {:error, :invalid}
      _malformed -> {:error, :malformed}
    end
  end

  def verify(_token, _secret, _opts), do: {:error, :malformed}

  # A shorter secret is guessed too easily; this is the host's mistake, so
  # it raises rather than failing every request quietly.
  defp check_secret!(secret) when is_binary(secret) and byte_size(secret) >= @min_secret, do: :ok

  defp check_secret!(_secret) do
    raise ArgumentError, "Ria.Token needs a secret of at least #{@min_secret} bytes"
  end

  defp check_signature(signed, signature, secret) do
    if :crypto.hash_equals(signature(signed, secret), pad(signature)),
      do: :ok,
      else: {:error, :invalid}
  end

  # hash_equals/2 needs two binaries of one size; a signature of another
  # size is wrong anyway, so it compares against an unequal one of the
  # right size instead of answering early.
  defp pad(signature) when byte_size(signature) == 43, do: signature
  defp pad(_signature), do: String.duplicate("!", 43)

  defp check_time(claims, now, leeway) do
    case {claims["exp"], claims["nbf"]} do
      {exp, _nbf} when not is_number(exp) -> {:error, :invalid}
      {exp, _nbf} when exp + leeway < now -> {:error, :expired}
      {_exp, nbf} when is_number(nbf) and nbf - leeway > now -> {:error, :not_yet_valid}
      _in_date -> {:ok, claims}
    end
  end

  defp signature(signed, secret),
    do: Base.url_encode64(:crypto.mac(:hmac, :sha256, secret, signed), padding: false)

  defp encode(map), do: Base.url_encode64(JSON.encode!(map), padding: false)

  defp decode(part) do
    with {:ok, json} <- Base.url_decode64(part, padding: false) do
      JSON.decode(json)
    end
  end

  defp now, do: System.system_time(:second)
end
