defmodule Ria.Page do
  @moduledoc """
  A page of the host system that the user can open
  (`c:Ria.Host.pages/1`).

    * `:path`: the route as the router writes it, for example
      `"/inventory/counts/:id"`.
    * `:label`: its name in the menu, for example `"Stock Counts"`.
    * `:section`: the menu section it sits in, or `nil`.

  The pages decide which links an answer may keep, and name the pages the
  articles are about.
  """

  @enforce_keys [:path, :label]
  defstruct [:path, :label, section: nil]

  @type t :: %__MODULE__{path: String.t(), label: String.t(), section: String.t() | nil}

  @doc """
  The page's name with its section, as a user finds it in the menu.

      iex> Ria.Page.name(%Ria.Page{path: "/inventory/stock", label: "Stock & Ledger", section: "Inventory"})
      "Inventory > Stock & Ledger"
  """
  @spec name(t()) :: String.t()
  def name(%__MODULE__{section: nil, label: label}), do: label
  def name(%__MODULE__{section: section, label: label}), do: section <> " > " <> label

  @doc """
  Whether `path`, a link target such as `"/inventory/counts/42?tab=lines"`,
  opens one of `pages`. A route's `:params` match any one segment.

      iex> pages = [%Ria.Page{path: "/inventory/counts/:id", label: "Count"}]
      iex> Ria.Page.opens?(pages, "/inventory/counts/42?tab=lines")
      true
      iex> Ria.Page.opens?(pages, "/inventory/counts")
      false
  """
  @spec opens?([t()], String.t()) :: boolean()
  def opens?(pages, path) when is_binary(path) do
    case segments(path) do
      {:ok, wanted} -> Enum.any?(pages, &route_matches?(&1.path, wanted))
      :error -> false
    end
  end

  @doc "The page in `pages` whose route is exactly `path`, or `nil`."
  @spec find([t()], String.t() | nil) :: t() | nil
  def find(_pages, nil), do: nil
  def find(pages, path), do: Enum.find(pages, &(&1.path == path))

  # Only a path on the same site counts: "/...", not "//host" or "https:".
  defp segments("/" <> _ = path) do
    if String.starts_with?(path, "//") do
      :error
    else
      path = path |> String.split(["?", "#"], parts: 2) |> hd()
      {:ok, String.split(path, "/", trim: true)}
    end
  end

  defp segments(_other), do: :error

  defp route_matches?(route, wanted) do
    pattern = String.split(route, "/", trim: true)

    length(pattern) == length(wanted) and
      pattern
      |> Enum.zip(wanted)
      |> Enum.all?(fn {expected, actual} ->
        String.starts_with?(expected, ":") or expected == actual
      end)
  end
end
