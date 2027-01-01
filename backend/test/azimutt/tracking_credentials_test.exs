defmodule Azimutt.TrackingCredentialsTest do
  use Azimutt.DataCase
  alias Azimutt.Tracking

  test "database credentials are not kept in events" do
    details = %{
      "$current_url" => "https://azimutt.app/new?database=postgres://u:secret@h/db",
      "error" => "can't connect to postgres://u:sec/ret@h:5432/db, or mysql%3A%2F%2Fu%3Asecret%40h",
      "nb" => 3,
      "source" => "https://azimutt.app/a?b=c"
    }

    {:ok, event} = Tracking.frontend_event("editor_source_creation_error", details, nil, nil, nil)
    assert event.details["$current_url"] == "https://azimutt.app/new"
    assert event.details["error"] == "can't connect to postgres://***@h:5432/db, or mysql%3A%2F%2F***@h"
    assert event.details["nb"] == 3
    assert event.details["source"] == "https://azimutt.app/a?b=c"
  end
end
