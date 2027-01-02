defmodule AzimuttWeb.UserSessionController do
  use AzimuttWeb, :controller
  alias Azimutt.Accounts
  alias Azimutt.Organizations
  alias Azimutt.Services.RecaptchaSrv
  alias Azimutt.Utils.Result
  alias AzimuttWeb.UserAuth
  action_fallback AzimuttWeb.FallbackController

  def new(conn, _params) do
    conn |> render("new.html", error_message: nil, register_path: register_path(conn))
  end

  def create(conn, %{"user" => %{"email" => email, "password" => password} = user_params} = params) do
    RecaptchaSrv.validate(params["g-recaptcha-response"])
    |> Result.flat_map(fn _ -> Accounts.get_user_by_email_and_password(email, password) end)
    |> Result.fold(
      fn err ->
        conn |> render("new.html", error_message: if(err == :not_found, do: "Email or Password invalid.", else: err), register_path: register_path(conn))
      end,
      fn user -> conn |> UserAuth.login_user_and_redirect(user, "password", user_params) end
    )
  end

  # nil when the visitor can't create an account, people coming from an invitation link always can
  defp register_path(conn) do
    if Accounts.registration_open?() do
      Routes.user_registration_path(conn, :new)
    else
      with %URI{path: "/invitations/" <> invitation_id} <- URI.parse(get_session(conn, :user_return_to) || ""),
           {:ok, invitation} <- Organizations.get_pending_invitation(invitation_id, DateTime.utc_now()) do
        Routes.user_registration_path(conn, :new, invitation: invitation.id)
      else
        _ -> nil
      end
    end
  end

  def delete(conn, _params) do
    conn |> UserAuth.log_out_user()
  end

  # a trick to redirect to the specified url after login
  def redirect_to(conn, %{"url" => url}) do
    conn |> redirect(to: local_path(conn, url) || Routes.user_dashboard_path(conn, :index))
  end

  # keep only the path of urls targeting this instance, to not redirect users to an external website
  defp local_path(conn, url) when is_binary(url) do
    with {:ok, uri} <- URI.new(url),
         true <- uri.host in [nil, conn.host, AzimuttWeb.Endpoint.host()],
         path = uri.path || "/",
         true <- String.starts_with?(path, "/") && !String.starts_with?(path, "//") && !String.contains?(path, "\\") do
      %URI{path: path, query: uri.query, fragment: uri.fragment} |> URI.to_string()
    else
      _ -> nil
    end
  end

  defp local_path(_conn, _url), do: nil
end
