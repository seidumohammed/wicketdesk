defmodule Wicketdesk.LimitHelpers do
  @moduledoc "Lowers a limit for one test. Those tests must not run with others."
  import ExUnit.Callbacks

  def set_limit(name, amount) do
    before = Application.fetch_env!(:wicketdesk, :limits)
    Application.put_env(:wicketdesk, :limits, Keyword.put(before, name, amount))
    on_exit(fn -> Application.put_env(:wicketdesk, :limits, before) end)
  end
end
