defmodule AzimuttWeb.Api.SwaggerTest do
  use AzimuttWeb.ConnCase, async: true

  # without `host` and `schemes`, Swagger UI calls the server displaying the page
  test "the API specification does not target a specific server", %{conn: conn} do
    spec = conn |> get("/api/v1/swagger/swagger.json") |> response(200) |> Jason.decode!()

    assert spec["basePath"] == "/api/v1"
    assert spec["paths"] |> Map.has_key?("/organizations/{organization_id}/projects")
    refute spec |> Map.has_key?("host")
    refute spec |> Map.has_key?("schemes")
  end

  test "the API specification warns that requests are real", %{conn: conn} do
    spec = conn |> get("/api/v1/swagger/swagger.json") |> response(200) |> Jason.decode!()

    assert spec["info"]["description"] =~ "Requests sent from this page are real"
  end
end
