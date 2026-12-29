defmodule Ria.Ecto.SettingsTest do
  use ExUnit.Case, async: true

  alias Ria.Ecto.Settings, as: Stored
  alias Ria.Settings
  alias Ria.TestSettingsRow

  @settings %Settings{
    mode: :ai,
    provider: "nvidia",
    base_url: "https://integrate.api.nvidia.com/v1",
    model: "deepseek-ai/deepseek-v4.1-flash",
    api_key: "nvapi-0123456789",
    daily_limit: 40,
    position: :top_left,
    launcher: :wide,
    guard_bypass: :block,
    redact: false
  }

  describe "settings_fields/1" do
    test "gives the host's schema the settings, and the key in a column that hides it" do
      assert TestSettingsRow.__schema__(:type, :settings) == :map
      assert :api_key in TestSettingsRow.__schema__(:redact_fields)
      refute inspect(%TestSettingsRow{api_key: "nvapi-0123456789"}) =~ "nvapi"
    end

    test "won't keep a key without the host saying how it is encrypted" do
      assert_raise ArgumentError, ~r/needs :key_type/, fn ->
        Code.compile_string("""
        defmodule Ria.Ecto.SettingsTest.NoKeyType do
          use Ecto.Schema
          import Ria.Ecto.Settings, only: [settings_fields: 1]

          schema "ria_settings" do
            settings_fields([])
          end
        end
        """)
      end
    end
  end

  describe "changeset/2 and to_settings/1" do
    test "keep the settings, and the key apart from them" do
      row = %TestSettingsRow{} |> Stored.changeset(@settings) |> Ecto.Changeset.apply_changes()

      refute Map.has_key?(row.settings, "api_key")
      refute inspect(row.settings) =~ "nvapi"
      assert row.api_key == "nvapi-0123456789"

      assert Stored.to_settings(row) == @settings
    end

    test "read back what a JSON column gives" do
      row = %TestSettingsRow{} |> Stored.changeset(@settings) |> Ecto.Changeset.apply_changes()
      row = %{row | settings: row.settings |> Jason.encode!() |> Jason.decode!()}

      assert Stored.to_settings(row) == @settings
    end

    test "change only what changed in a row saved before" do
      saved = %TestSettingsRow{
        settings: Settings.to_stored(@settings),
        api_key: "nvapi-0123456789"
      }

      changeset = Stored.changeset(saved, %{@settings | daily_limit: 10})
      assert Ecto.Changeset.get_change(changeset, :settings)["daily_limit"] == 10
      refute Ecto.Changeset.changed?(changeset, :api_key)
    end

    test "read a row with nothing saved as the defaults" do
      assert Stored.to_settings(%TestSettingsRow{settings: nil}) == %Settings{}
    end
  end
end
