defmodule Ria.TokenTest do
  use ExUnit.Case, async: true
  doctest Ria.Token

  alias Ria.Token

  @secret "a-secret-of-at-least-32-bytes-long!!"
  @now 1_798_531_200

  # Signed by Python's standard library (hmac, hashlib), not by Ria: what any
  # language's JWT library makes. The second has no "typ", as some write it.
  @outside "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1c2VyLTQyIiwibmFtZSI6IkFtaW5hIiwicm9sZXMiOlsiU3RvcmUgS2VlcGVyIl0sImV4cCI6NDEwMjQ0NDgwMH0.R0QYbPYxfT2bMZ7KKrYfIV5tl4r5e99nWfMhr9GAGnI"
  @outside_no_typ "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyLTQyIiwibmFtZSI6IkFtaW5hIiwicm9sZXMiOlsiU3RvcmUgS2VlcGVyIl0sImV4cCI6NDEwMjQ0NDgwMH0.A44xKBgJSIodVmMGOihWpsVgHwhO5ezJ9d93oxAgLL4"

  describe "sign/3 and verify/3" do
    test "carry the claims, with when it was signed and when it stops working" do
      token = Token.sign(%{sub: "user-1", manages: ["articles"]}, @secret, now: @now, ttl: 60)

      assert {:ok, claims} = Token.verify(token, @secret, now: @now + 59)

      assert claims == %{
               "sub" => "user-1",
               "manages" => ["articles"],
               "iat" => @now,
               "exp" => @now + 60
             }
    end

    test "keep the claims' own expiry, and default to fifteen minutes" do
      token = Token.sign(%{"exp" => @now + 5}, @secret, now: @now)
      assert {:ok, %{"exp" => exp}} = Token.verify(token, @secret, now: @now)
      assert exp == @now + 5

      token = Token.sign(%{}, @secret, now: @now)
      assert {:ok, %{"exp" => exp}} = Token.verify(token, @secret, now: @now)
      assert exp == @now + 900
    end

    test "take tokens signed elsewhere, with or without their type" do
      assert {:ok, %{"sub" => "user-42", "roles" => ["Store Keeper"]}} =
               Token.verify(@outside, @secret)

      assert {:ok, %{"name" => "Amina"}} = Token.verify(@outside_no_typ, @secret)
    end
  end

  describe "verify/3 refuses" do
    test "another secret's token, or one changed after signing" do
      assert Token.verify(@outside, String.duplicate("z", 36)) == {:error, :invalid}

      [header, _payload, signature] = String.split(@outside, ".")
      forged = encode(%{"sub" => "admin", "exp" => 4_102_444_800})
      assert Token.verify("#{header}.#{forged}.#{signature}", @secret) == {:error, :invalid}

      assert Token.verify("#{header}.#{forged}.short", @secret) == {:error, :invalid}
    end

    test "any algorithm but HS256, and a header it would have to understand" do
      payload = encode(%{"sub" => "admin", "exp" => 4_102_444_800})

      assert Token.verify(encode(%{"alg" => "none"}) <> "." <> payload <> ".", @secret) ==
               {:error, :invalid}

      for header <- [%{"alg" => "HS512"}, %{"alg" => "HS256", "crit" => ["b64"]}] do
        signed = encode(header) <> "." <> payload
        assert Token.verify(signed <> "." <> sign(signed), @secret) == {:error, :invalid}
      end
    end

    test "a token out of date, allowing for a little clock drift" do
      token = Token.sign(%{}, @secret, now: @now, ttl: 60)

      assert {:ok, _claims} = Token.verify(token, @secret, now: @now + 85)
      assert Token.verify(token, @secret, now: @now + 91) == {:error, :expired}
      assert Token.verify(token, @secret, now: @now + 61, leeway: 0) == {:error, :expired}

      early = Token.sign(%{"nbf" => @now + 300}, @secret, now: @now)
      assert Token.verify(early, @secret, now: @now) == {:error, :not_yet_valid}
    end

    test "a token that never stops working" do
      payload = encode(%{"sub" => "user-1"})
      signed = encode(%{"alg" => "HS256"}) <> "." <> payload
      assert Token.verify(signed <> "." <> sign(signed), @secret) == {:error, :invalid}
    end

    test "what isn't a token" do
      too_big = String.duplicate("a", 8_193)

      for token <- ["", "a.b", "a.b.c.d", "!!.!!.!!", too_big, nil, 42] do
        assert Token.verify(token, @secret) == {:error, :malformed}
      end

      # Signed, but its claims aren't JSON: the signature is checked first.
      signed = encode(%{"alg" => "HS256"}) <> "." <> Base.url_encode64("not json", padding: false)
      assert Token.verify(signed <> "." <> sign(signed), @secret) == {:error, :malformed}
      assert Token.verify(signed <> "." <> sign("other"), @secret) == {:error, :invalid}
    end
  end

  test "a short secret is the host's mistake, and raises" do
    assert_raise ArgumentError, ~r/at least 32 bytes/, fn -> Token.sign(%{}, "short") end
    assert_raise ArgumentError, ~r/at least 32 bytes/, fn -> Token.verify(@outside, "short") end
  end

  defp encode(map), do: Base.url_encode64(JSON.encode!(map), padding: false)

  defp sign(signed),
    do: Base.url_encode64(:crypto.mac(:hmac, :sha256, @secret, signed), padding: false)
end
