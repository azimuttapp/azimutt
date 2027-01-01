defmodule AzimuttWeb.ScriptHelpers do
  @moduledoc "Helpers to safely write external values in html pages."

  @doc """
  Serialize a value as a JavaScript literal, quotes included: use it as is, never between quotes or backticks.
  `<`, `>` and `&` are escaped so the value can't close the script tag.
  ## Examples
      iex> js_value("it's `ok`") |> Phoenix.HTML.safe_to_string()
      ~S("it's `ok`")
      iex> js_value("</script>") |> Phoenix.HTML.safe_to_string()
      ~S("\\u003C\\/script\\u003E")
      iex> js_value(nil) |> Phoenix.HTML.safe_to_string()
      "null"
  """
  def js_value(value) do
    value
    |> Jason.encode!(escape: :html_safe)
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
    |> String.replace("&", "\\u0026")
    |> Phoenix.HTML.raw()
  end

  @doc """
  Render messages coming from another service: keep basic formatting & links, everything else is shown as text.
  ## Examples
      iex> simple_html("Status <b>500</b><script>") |> Phoenix.HTML.safe_to_string()
      "Status <b>500</b>&lt;script&gt;"
  """
  def simple_html(message) do
    message
    |> to_string()
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
    |> String.replace(~r{&lt;(/?(?:b|strong|i|em|br|p|a|span)|br ?/)&gt;}, "<\\1>")
    |> String.replace(~r{&lt;(a|span)((?: (?:class|target|rel)=&quot;[\w :./-]*&quot;| href=&quot;(?:https?://|mailto:)[^\s"'<>`]*?&quot;)+)&gt;}, fn tag ->
      tag |> String.replace("&lt;", "<") |> String.replace("&gt;", ">") |> String.replace("&quot;", "\"")
    end)
    |> Phoenix.HTML.raw()
  end
end
