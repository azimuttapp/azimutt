defmodule AzimuttWeb.UserRegistrationController do
  use AzimuttWeb, :controller
  alias Azimutt.Accounts
  alias Azimutt.Accounts.User
  alias Azimutt.Organizations
  alias Azimutt.Services.RecaptchaSrv
  alias Azimutt.Utils.Mapx
  alias Azimutt.Utils.Result
  alias AzimuttWeb.UserAuth
  import AzimuttWeb.Utils.ControllerHelpers, only: [to_message: 1]
  action_fallback AzimuttWeb.FallbackController

  def new(conn, params) do
    now = DateTime.utc_now()

    with {:ok, invitation} <- check_access(params, now) do
      attrs = if(invitation, do: %{email: invitation.sent_to}, else: %{})
      render(conn, "new.html", changeset: Accounts.change_user_registration(attrs, %User{}, now), invitation: invitation)
    end
  end

  def create(conn, %{"user" => _} = params) do
    now = DateTime.utc_now()

    with {:ok, invitation} <- check_access(params, now),
         do: register(conn, params, invitation, now)
  end

  # same page as for any bad request, but without an exception having the whole request, so the invitation link, in its message
  def create(conn, _params), do: conn |> put_status(:bad_request) |> put_layout(false) |> put_root_layout(false) |> put_view(AzimuttWeb.ErrorView) |> render("400.html")

  # the invitation is needed only when the registration is disabled, it's checked again on the account creation
  defp check_access(params, now) do
    if Accounts.registration_open?() do
      {:ok, nil}
    else
      Organizations.get_pending_invitation(params["invitation"], now) |> Result.map_error(fn _ -> :registration_disabled end)
    end
  end

  defp register(conn, %{"user" => user_params} = params, invitation, now) do
    auth_method = "password"
    attrs = user_params |> Map.take(["name", "email", "password"]) |> Mapx.atomize() |> Map.put(:avatar, Faker.Avatar.image_url())

    user_result =
      RecaptchaSrv.validate(params["g-recaptcha-response"])
      |> Result.flat_map(fn _ -> Accounts.register_password_user(attrs, UserAuth.get_attribution(conn), now, invitation && invitation.id) end)

    case user_result do
      {:ok, user} ->
        Accounts.send_email_confirmation(user, &Routes.user_confirmation_url(conn, :confirm, &1))

        conn
        |> put_flash(
          :info,
          if Azimutt.config(:require_email_confirmation) && !Azimutt.config(:skip_email_confirmation) do
            "Azimutt account created, please check your emails to validate it and then access Azimutt."
          else
            "Welcome to Azimutt 🥳"
          end
        )
        |> UserAuth.login_user(user, auth_method)
        |> redirect(to: if(invitation, do: Routes.invitation_path(conn, :show, invitation.id), else: Routes.user_dashboard_path(conn, :index)))

      {:error, :registration_disabled} ->
        {:error, :registration_disabled}

      {:error, %Ecto.Changeset{} = changeset} ->
        conn |> render("new.html", changeset: changeset, invitation: invitation)

      # anything else (organization creation, mostly Stripe, or recaptcha): no account has been created
      {:error, err} ->
        conn
        |> put_flash(:error, "#{to_message(err)}. Your account was not created, please retry in a few minutes or contact #{Azimutt.config(:support_email)} if it persists.")
        |> render("new.html", changeset: Accounts.change_user_registration(attrs, %User{}, now), invitation: invitation)
    end
  end
end
