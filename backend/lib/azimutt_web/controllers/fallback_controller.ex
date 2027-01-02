defmodule AzimuttWeb.FallbackController do
  @moduledoc """
  Translates controller action results into valid `Plug.Conn` responses.
  See `Phoenix.Controller.action_fallback/1` for more details.
  """
  use AzimuttWeb, :controller
  import AzimuttWeb.Utils.ControllerHelpers, only: [registration_disabled_message: 0, to_message: 1]

  # This clause handles errors returned by Ecto's insert/update/delete.
  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(AzimuttWeb.ChangesetView)
    |> render("error.json", changeset: changeset)
  end

  def call(conn, {:error, :unauthorized}) do
    conn
    |> put_status(:unauthorized)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("401.html", message: "Unauthorized")
  end

  def call(conn, {:error, :forbidden}) do
    conn
    |> put_status(:forbidden)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("403.html", message: "Forbidden")
  end

  def call(conn, {:error, :registration_disabled}) do
    conn
    |> put_status(:forbidden)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("403.html", message: registration_disabled_message())
  end

  def call(conn, {:error, :not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("404.html", message: "Not Found")
  end

  def call(conn, {:error, :gone}) do
    conn
    |> put_status(:gone)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("410.html", message: "Gone")
  end

  # `to_message` as the error can be any shape (ex: `{:stripe, message}`) and the 500 template can only render a string
  def call(conn, {:error, err}) do
    conn
    |> put_status(:internal_server_error)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("500.html", message: to_message(err))
  end

  def call(_conn, {:ok, response}) do
    response
  end

  def call(conn, _params) do
    conn
    |> put_status(:internal_server_error)
    |> put_view(AzimuttWeb.ErrorView)
    |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
    |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
    |> render("500.html", message: "Unexpected error :/")
  end
end
