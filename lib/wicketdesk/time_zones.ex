defmodule Wicketdesk.TimeZones do
  @moduledoc """
  Time zone names for menus, such as `Africa/Accra`.

  The list is read when the app is compiled, from the same official data
  that the `tz` library uses to work out local times.
  """

  @regions ~w(Africa America Antarctica Asia Atlantic Australia Europe Indian Pacific)

  @files Path.wildcard(
           "#{Mix.Project.deps_paths()[:tz]}/priv/tzdata*/{africa,antarctica,asia,australasia,backward,europe,northamerica,southamerica}"
         )

  for file <- @files, do: @external_resource(file)

  @zones (for file <- @files,
              line <- File.stream!(file),
              name <-
                (case String.split(line) do
                   ["Zone", name | _] -> [name]
                   ["Link", _target, name | _] -> [name]
                   _ -> []
                 end),
              hd(String.split(name, "/")) in @regions,
              uniq: true do
            name
          end)
         |> Enum.sort()

  if length(@zones) < 300, do: raise("time zone names could not be read")

  def all, do: ["Etc/UTC" | @zones]
end
