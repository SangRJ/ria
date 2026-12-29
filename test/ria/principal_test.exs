defmodule Ria.PrincipalTest do
  use ExUnit.Case, async: true
  doctest Ria.Principal

  alias Ria.Principal

  test "a person manages only the areas they were given" do
    principal = %Principal{manages: [:settings, :insights]}

    assert Principal.manages?(principal, :settings)
    assert Principal.manages?(principal, :insights)
    refute Principal.manages?(principal, :articles)
  end

  test "a malformed :manages manages nothing" do
    refute Principal.manages?(%Principal{manages: nil}, :settings)
    refute Principal.manages?(%Principal{manages: :settings}, :settings)
  end

  describe "from_claims/1" do
    test "reads a signed token's claims, and keeps them all for the host" do
      claims = %{
        "sub" => "u-7",
        "audience" => "platform",
        "roles" => ["Support"],
        "branch" => "Lusaka",
        "branches" => ["Ndola"],
        "modules" => ["stock", "ledger"],
        "access" => ["Stock: view in Lusaka"],
        "locale" => "fr",
        "manages" => ["support", "insights"],
        "permissions" => ["stock.view"]
      }

      assert %Principal{
               audience: :platform,
               roles: ["Support"],
               branch: "Lusaka",
               branches: ["Ndola"],
               modules: ["stock", "ledger"],
               access: ["Stock: view in Lusaka"],
               locale: "fr",
               manages: [:insights, :support],
               private: ^claims
             } = Principal.from_claims(claims)
    end

    test "leaves out what isn't the right type, rather than guess" do
      principal =
        Principal.from_claims(%{
          "audience" => "everyone",
          "roles" => "Admin",
          "modules" => ["stock", 7, nil],
          "branch" => "",
          "locale" => 12,
          "manages" => "settings"
        })

      assert %Principal{
               audience: :tenant,
               roles: [],
               modules: ["stock"],
               branch: nil,
               locale: "en",
               manages: []
             } = principal
    end
  end
end
