defmodule Ria.ProfileTest do
  use ExUnit.Case, async: true
  doctest Ria.Profile

  alias Ria.Profile

  @valid [system_name: "Acme ERP", description: "An ERP for small businesses."]

  describe "new/1" do
    test "builds a profile with defaults from the required fields" do
      assert {:ok, profile} = Profile.new(@valid)

      assert %Profile{
               name: "R.I.A",
               system_name: "Acme ERP",
               description: "An ERP for small businesses.",
               in_scope: [],
               out_of_scope: [],
               support: nil,
               decline: "I can only help with questions about Acme ERP.",
               blocked: "I can't help with that. Ask me how to do something in Acme ERP.",
               paused: "I can't take more questions from you today.",
               locale: "en"
             } = profile
    end

    test "the lockout's words end with how to reach a person, and both can be the host's" do
      assert {:ok, %Profile{paused: "I can't take more questions from you today. Call 555."}} =
               Profile.new(@valid ++ [support: "Call 555."])

      assert {:ok, %Profile{blocked: "No.", paused: "Later."}} =
               Profile.new(@valid ++ [blocked: "No.", paused: "Later."])

      assert Profile.new(@valid ++ [blocked: " "]) == {:error, {:invalid, :blocked}}
    end

    test "accepts a map as well as a keyword list" do
      assert {:ok, %Profile{system_name: "Acme ERP"}} = Profile.new(Map.new(@valid))
    end

    test "keeps every optional field the host sets" do
      attrs =
        @valid ++
          [
            name: "Ria",
            in_scope: ["Using Acme ERP's screens"],
            out_of_scope: ["General tax advice"],
            support: "Ask your administrator",
            decline: "Sorry, I only know Acme ERP.",
            locale: "en",
            example: "How do I write off damaged stock?"
          ]

      assert {:ok, profile} = Profile.new(attrs)
      assert profile.example == "How do I write off damaged stock?"
      assert profile.in_scope == ["Using Acme ERP's screens"]
      assert profile.out_of_scope == ["General tax advice"]
      assert profile.support == "Ask your administrator"
      assert profile.decline == "Sorry, I only know Acme ERP."
    end

    test "lets a host give the assistant another name" do
      assert {:ok, %Profile{name: "Vee"}} = Profile.new(@valid ++ [name: "Vee"])
    end

    test "names every missing required field" do
      assert Profile.new([]) == {:error, {:missing, [:system_name, :description]}}
      assert Profile.new(system_name: "Acme ERP") == {:error, {:missing, [:description]}}
    end

    test "rejects unknown fields so a typo is caught" do
      assert Profile.new(@valid ++ [out_of_scop: [], colour: "blue"]) ==
               {:error, {:unknown, [:colour, :out_of_scop]}}
    end

    test "rejects blank or non-text values" do
      assert Profile.new(system_name: "  ", description: "An ERP.") ==
               {:error, {:invalid, :system_name}}

      assert Profile.new(@valid ++ [name: ""]) == {:error, {:invalid, :name}}
      assert Profile.new(@valid ++ [locale: :en]) == {:error, {:invalid, :locale}}
      assert Profile.new(@valid ++ [support: ""]) == {:error, {:invalid, :support}}
      assert Profile.new(@valid ++ [example: " "]) == {:error, {:invalid, :example}}
    end

    test "rejects scope lists that aren't lists of text" do
      assert Profile.new(@valid ++ [in_scope: "screens"]) == {:error, {:invalid, :in_scope}}

      assert Profile.new(@valid ++ [out_of_scope: ["ok", ""]]) ==
               {:error, {:invalid, :out_of_scope}}
    end

    test "accepts support and the example left as nil" do
      assert {:ok, %Profile{support: nil, example: nil}} =
               Profile.new(@valid ++ [support: nil, example: nil])
    end
  end
end
