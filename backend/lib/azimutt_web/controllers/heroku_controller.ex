# Heroku partner portal: https://addons-next.heroku.com
# handle specific Heroku needs for https://elements.heroku.com/addons#data-store-utilities
# see https://devcenter.heroku.com/categories/building-add-ons
# see https://devcenter.heroku.com/articles/building-an-add-on
# see https://devcenter.heroku.com/articles/add-on-single-sign-on
defmodule AzimuttWeb.HerokuController do
  use AzimuttWeb, :controller
  alias Azimutt.Accounts
  alias Azimutt.Heroku
  alias Azimutt.Projects
  alias Azimutt.Utils.Crypto
  alias Azimutt.Utils.Result
  alias Azimutt.Utils.Stringx
  alias AzimuttWeb.UserAuth
  action_fallback AzimuttWeb.FallbackController

  # helper to ease heroku testing in local
  def index(conn, _params) do
    # defined as env variable (see .env), don't use env vars to make leak impossible
    heroku = %{
      addon_id: "azimutt-dev",
      password: "pass",
      sso_salt: "salt"
    }

    resources = Heroku.all_resources()
    conn |> render("index.html", heroku: heroku, resources: resources)
  end

  # https://devcenter.heroku.com/articles/add-on-single-sign-on
  # https://devcenter.heroku.com/articles/building-an-add-on#the-provisioning-request-example-request
  # TODO: should update user when github login after heroku sso? (create heroku_auth & github_auth tables?)
  # TODO: get user_id also for better auth if user change email
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def login(conn, %{"resource_id" => resource_id, "timestamp" => timestamp, "resource_token" => token, "email" => email, "app" => app}) do
    now = DateTime.utc_now()
    now_ts = System.os_time(:second)
    salt = Azimutt.config(:heroku_sso_salt)
    older_than_5_min = String.to_integer(timestamp) < now_ts - 5 * 60
    expected_token = build_token(resource_id, salt, timestamp)
    invalid_token = !Plug.Crypto.secure_compare(expected_token, token)

    user_params = %{
      name: email |> String.split("@") |> hd(),
      email: email,
      avatar: "https://www.gravatar.com/avatar/#{Crypto.md5(email)}?s=150&d=robohash",
      provider: "heroku",
      provider_uid: email,
      provider_data: %{app: app, resource_id: resource_id}
    }

    if invalid_token || older_than_5_min do
      {:error, :forbidden}
    else
      with {:ok, resource} <- Heroku.get_resource(resource_id),
           {:ok, user} <-
             get_or_register_user(conn, resource_id, user_params, now),
           {:ok, resource} <- Heroku.set_app_if_needed(resource, app, now),
           {:ok, resource} <- Heroku.set_organization_if_needed(resource, user, now),
           {:ok, _} <- Heroku.add_member_if_needed(resource.organization, user) do
        conn = conn |> UserAuth.heroku_sso(resource, user)
        project = Projects.list_projects(resource.organization, user) |> Enum.sort_by(& &1.updated_at, {:desc, DateTime}) |> List.first()

        if project do
          conn |> redirect(to: Routes.elm_path(conn, :project_show, resource.organization.id, project.id))
        else
          conn |> redirect(to: Routes.heroku_path(conn, :show, resource.id))
        end
      end
      |> case do
        {:error, :not_found} ->
          {:error, :not_found}

        {:error, :deleted} ->
          {:error, :gone}

        {:error, :registration_disabled} ->
          {:error, :registration_disabled}

        {:error, :sso_login_required} ->
          conn
          |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
          |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
          |> render("error_login_required.html", provider: "Heroku", email: email)

        {:error, :too_many_members} ->
          conn
          |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
          |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
          |> render("error_too_many_members.html", heroku_app: app)

        {:error, :member_limit_reached} ->
          conn
          |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
          |> put_root_layout({AzimuttWeb.LayoutView, "root_hfull.html"})
          |> render("error_member_limit_reached.html", heroku_app: app)

        {:error, err} ->
          conn |> put_flash(:error, "Authentication failed: #{Stringx.inspect(err)}") |> redirect(to: Routes.website_path(conn, :index))

        conn ->
          conn
      end
    end
  end

  def show(conn, %{"resource_id" => resource_id}) do
    current_user = conn.assigns.current_user
    resource = conn.assigns.heroku

    if resource.id == resource_id do
      conn
      |> put_layout({AzimuttWeb.LayoutView, "empty.html"})
      |> put_root_layout({AzimuttWeb.LayoutView, "empty.html"})
      |> render("show.html",
        resource: resource,
        user: current_user,
        color: "#79589f",
        dark_20: "#61467f",
        dark_50: "#3c2c4f",
        light_20: "#9478b4"
      )
    else
      {:error, :forbidden}
    end
  end

  defp get_or_register_user(conn, resource_id, user_params, now) do
    case Accounts.get_user_for_sso("heroku", resource_id, user_params.email, conn.assigns.current_user) do
      {:error, :not_found} -> Accounts.register_heroku_user(user_params, UserAuth.get_attribution(conn), now) |> Result.tap(&send_confirmation(conn, &1))
      result -> result
    end
  end

  # the SSO doesn't sign the email, so it has to be confirmed
  defp send_confirmation(conn, user), do: Accounts.send_email_confirmation(user, &Routes.user_confirmation_url(conn, :confirm, &1))

  defp build_token(resource_id, salt, timestamp), do: Crypto.sha1("#{resource_id}:#{salt}:#{timestamp}")
end
