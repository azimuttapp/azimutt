defmodule Azimutt.Accounts do
  @moduledoc "The Accounts context."
  require Logger
  import Ecto.Query, warn: false
  alias Azimutt.Repo
  alias Azimutt.Accounts.{User, UserAuthToken, UserNotifier, UserProfile, UserToken}
  alias Azimutt.CleverCloud
  alias Azimutt.Heroku
  alias Azimutt.Organizations
  alias Azimutt.Organizations.OrganizationMember
  alias Azimutt.Tracking
  alias Azimutt.Utils.Result

  ## Database getters

  def get_user(id) when is_binary(id), do: Repo.get(User, id) |> Result.from_nillable()

  def get_user_by_provider(provider, provider_uid) when is_binary(provider) and is_binary(provider_uid),
    do: Repo.get_by(User, provider: provider, provider_uid: provider_uid) |> Result.from_nillable()

  def get_user_by_provider(_provider, _provider_uid), do: {:error, :not_found}

  def get_user_by_email(email) when is_binary(email),
    do: Repo.get_by(User, email: email) |> Result.from_nillable()

  def get_user_by_email(_email), do: {:error, :not_found}

  @doc """
  Get the user to log in for an add-on SSO (Heroku or Clever Cloud).

  The account has to be created from this same resource, or the user has to be already logged in.
  """
  def get_user_for_sso(provider, resource_id, email, maybe_current_user) do
    get_user_by_email(email)
    |> Result.filter(
      fn user ->
        same_user = maybe_current_user != nil && maybe_current_user.id == user.id
        same_resource = user.provider == provider && (user.provider_data || %{})["resource_id"] == resource_id
        same_user || (!user.is_admin && (same_resource || already_sso_member?(provider, resource_id, user)))
      end,
      :sso_login_required
    )
  end

  # members of the add-on organization at this date keep their direct access
  @sso_members_until ~U[2027-01-02 00:00:00Z]
  defp already_sso_member?(provider, resource_id, %User{} = user) do
    resource = %{"clever_cloud" => CleverCloud.Resource, "heroku" => Heroku.Resource}[provider]

    resource
    |> join(:inner, [r], m in OrganizationMember, on: m.organization_id == r.organization_id)
    |> where([r, m], r.id == ^resource_id and is_nil(r.deleted_at) and m.user_id == ^user.id)
    |> where([r, m], r.created_at < ^@sso_members_until and m.created_at < ^@sso_members_until)
    |> Repo.exists?()
  end

  def get_user_by_email_and_password(email, password) when is_binary(email) and is_binary(password) do
    get_user_by_email(email)
    |> Result.filter(fn user -> User.valid_password?(user, password) end, :not_found)
  end

  def get_user_by_email_and_password(_email, _password), do: {:error, :not_found}

  ## User registration

  def change_user_registration(attrs, %User{} = user, now) do
    User.password_creation_changeset(user, attrs, now, hash_password: false)
  end

  @doc """
  Can anyone create an account? If not (see `DISABLE_REGISTRATION`), only invited people can.

  The first account is always possible, otherwise a new instance can't be used.
  """
  def registration_open?, do: !Azimutt.config(:disable_registration) || !Repo.exists?(User)

  @doc "`invitation_id` comes from the invitation link. It does not prove the access to the email: organization owners can also see the link."
  def register_password_user(attrs, attribution, now, invitation_id \\ nil) do
    %User{}
    |> User.password_creation_changeset(attrs |> with_data(attribution), now)
    |> register_user("password", fn ->
      ids = Organizations.lock_pending_invitations(attrs[:email], now)
      if(invitation_id in ids, do: ids, else: [])
    end)
  end

  def register_github_user(user_attrs, profile_attrs, attribution, now) do
    %User{}
    |> User.github_creation_changeset(user_attrs |> with_data(attribution), now)
    # without the invitation link, the email has to be verified by GitHub
    |> register_user("github", fn -> if(user_attrs[:confirmed_at], do: Organizations.lock_pending_invitations(user_attrs[:email], now), else: []) end)
    |> Result.tap(fn user -> create_profile(user, profile_attrs) end)
  end

  def register_clever_cloud_user(attrs, attribution, now) do
    %User{}
    |> User.clever_cloud_creation_changeset(attrs |> with_data(attribution), now)
    |> register_user("clever_cloud", &no_invitation/0)
  end

  def register_heroku_user(attrs, attribution, now) do
    %User{}
    |> User.heroku_creation_changeset(attrs |> with_data(attribution), now)
    |> register_user("heroku", &no_invitation/0)
  end

  # add-ons SSO don't sign the email, so an invitation can't be trusted
  defp no_invitation, do: []

  defp with_data(attrs, attribution) do
    if attribution do
      attrs
      |> Map.put(:data, %{
        attributed_from: attribution["event"],
        attributed_to: attribution["ref"] || attribution["via"] || attribution["utm_source"] || attribution["referer"]
      })
    else
      attrs |> Map.put(:data, %{})
    end
  end

  # every account creation goes through here, `get_invitations` is called only when the registration is disabled
  defp register_user(changeset, method, get_invitations) do
    Ecto.Multi.new()
    |> Ecto.Multi.run(:registration, fn _repo, _changes -> check_registration(get_invitations) end)
    |> Ecto.Multi.insert(:user, fn _changes -> changeset end)
    |> Ecto.Multi.run(:invitations, fn _repo, %{registration: ids, user: user} -> {:ok, if(ids != [], do: Organizations.set_invitations_user(ids, user))} end)
    |> Ecto.Multi.run(:organization, fn _repo, %{user: user} -> Organizations.create_personal_organization(user) end)
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user}} ->
        Tracking.user_created(user, method, if(user.data, do: user.data.attributed_to, else: nil))

        if Azimutt.config(:global_organization) do
          OrganizationMember.new_member_changeset(Azimutt.config(:global_organization), user, nil) |> Repo.insert()
        end

        {:ok, user}

      {:error, :registration, err, _} ->
        {:error, err}

      {:error, :user, changeset, _} ->
        {:error, changeset}

      {:error, :organization, {:stripe, message}, _} ->
        {:error, {:stripe, message}}

      {:error, :organization, err, _} ->
        Logger.error("Can't create personal organization with #{method} registration: #{inspect(err)}")
        {:error, {:organization, "Can't create your organization"}}
    end
  end

  # returns the ids of the invitations used to register
  defp check_registration(get_invitations) do
    if Azimutt.config(:disable_registration) do
      ids = get_invitations.()
      if(ids != [] || first_user?(), do: {:ok, ids}, else: {:error, :registration_disabled})
    else
      {:ok, []}
    end
  end

  # the lock is kept until the end of the transaction: with concurrent registrations, only one can be the first
  @first_user_lock 348
  defp first_user? do
    if Repo.exists?(User) do
      false
    else
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@first_user_lock])
      !Repo.exists?(User)
    end
  end

  ## Profile

  def set_onboarding(%User{} = user, onboarding, now) do
    user
    |> User.onboarding_changeset(%{onboarding: onboarding})
    |> User.update_changeset(now)
    |> Repo.update()
  end

  def get_or_create_profile(%User{} = user) do
    Repo.get_by(UserProfile, user_id: user.id)
    |> Result.from_nillable()
    |> Result.flat_map_error(fn _ -> create_profile(user, %{}) end)
    |> Result.map(fn p -> p |> Repo.preload([:user, :team_organization]) end)
  end

  defp create_profile(%User{} = user, attrs) do
    %UserProfile{}
    |> UserProfile.creation_changeset(user, attrs)
    |> Repo.insert()
  end

  def change_profile(%UserProfile{} = profile, now, allowed_attrs) do
    {required_attrs, optional_attrs} = allowed_attrs

    profile
    |> UserProfile.changeset(%{}, now, required_attrs, optional_attrs)
  end

  def set_profile(%UserProfile{} = profile, attrs, now, allowed_attrs) do
    {required_attrs, optional_attrs} = allowed_attrs

    profile
    |> create_or_update_profile_organization(attrs)
    |> Result.map(fn attrs -> profile |> UserProfile.changeset(attrs, now, required_attrs, optional_attrs) end)
    |> Result.flat_map(fn changeset -> changeset |> Repo.update() end)
  end

  defp create_or_update_profile_organization(%UserProfile{} = profile, attrs) do
    orga_attrs = attrs["team_organization"]
    # never trust an organization id coming from the form
    attrs = attrs |> Map.delete("team_organization_id")

    if orga_attrs["create"] == "true" && orga_attrs["name"] != "" do
      if profile.team_organization && Organizations.has_owner?(profile.team_organization, profile.user) do
        Organizations.update_organization(orga_attrs, profile.team_organization, profile.user)
      else
        Organizations.create_non_personal_organization(orga_attrs |> Map.put("logo", Faker.Avatar.image_url()), profile.user)
      end
    else
      {:ok, nil}
    end
    |> Result.map(fn organization ->
      if organization do
        attrs |> Map.put("team_organization_id", organization.id)
      else
        attrs
      end
    end)
  end

  def set_start_checklist(%User{} = user, values) do
    user
    |> User.start_checklist_changeset(values)
    |> Repo.update()
  end

  ## Settings

  def change_user_infos(%User{} = user, attrs \\ %{}) do
    User.infos_changeset(user, attrs)
  end

  def update_user_infos(%User{} = user, attrs, now) do
    user
    |> User.infos_changeset(attrs)
    |> User.update_changeset(now)
    |> Repo.update()
  end

  def change_user_email(%User{} = user, attrs \\ %{}) do
    User.email_changeset(user, attrs)
  end

  def apply_user_email(%User{} = user, password, attrs) do
    user
    |> User.email_changeset(attrs)
    |> User.validate_current_password(password)
    |> Ecto.Changeset.apply_action(:update)
  end

  # `user` object has email updated in-memory but not persisted
  def send_email_update(%User{} = user, previous_email, url_fun) when is_function(url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{previous_email}")

    Repo.insert!(user_token)
    UserNotifier.send_email_update(user, previous_email, url_fun.(encoded_token))
  end

  @doc """
  Updates the user email using the given token.

  If the token matches, the user email is updated and the token is deleted.
  The confirmed_at date is also updated to the current time.
  """
  def update_user_email(%User{} = user, token, now) do
    context = "change:#{user.email}"

    with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
         %UserToken{sent_to: email} <- Repo.one(query),
         {:ok, _} <- Repo.transaction(user_email_multi(user, email, context, now)) do
      :ok
    else
      _ -> :error
    end
  end

  defp user_email_multi(%User{} = user, email, context, now) do
    changeset =
      user
      |> User.email_changeset(%{email: email})
      |> User.confirm_changeset(now)
      |> User.update_changeset(now)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, [context]))
  end

  def change_user_password(%User{} = user, attrs \\ %{}) do
    User.password_changeset(user, attrs, hash_password: false)
  end

  def update_user_password(%User{} = user, current_password, attrs, now) do
    perform_update_user_password(user, attrs, &User.validate_current_password(&1, current_password), now)
  end

  def set_user_password(%User{} = user, attrs, now) do
    perform_update_user_password(user, attrs, &User.validate_no_password(&1), now)
  end

  defp perform_update_user_password(%User{} = user, attrs, validate, now) do
    changeset =
      user
      |> User.password_changeset(attrs)
      |> validate.()
      |> User.update_changeset(now)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, :all))
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user}} -> {:ok, user}
      {:error, :user, changeset, _} -> {:error, changeset}
    end
  end

  def remove_user_password(%User{} = user, current_password, now) do
    user
    |> User.remove_password_changeset()
    |> User.validate_current_password(current_password)
    |> User.update_changeset(now)
    |> Repo.update()
  end

  def set_user_provider(%User{} = user, attrs, now) do
    user
    |> User.provider_changeset(attrs)
    |> User.update_changeset(now)
    |> Repo.update()
  end

  @doc """
  Link a provider to a user found by email, the provider must have verified this email.

  If the account email was never confirmed, someone else may have created it: remove every existing access before linking.
  """
  def link_user_provider(%User{} = user, attrs, now) do
    cond do
      # keep the link with the add-on, otherwise its SSO would not work anymore
      user.confirmed_at && user.provider in ["heroku", "clever_cloud"] -> {:ok, user}
      user.confirmed_at -> set_user_provider(user, attrs, now)
      true -> confirm_with_provider(user, attrs, now)
    end
  end

  defp confirm_with_provider(%User{} = user, attrs, now) do
    changeset =
      user
      |> User.provider_changeset(attrs)
      |> Ecto.Changeset.put_change(:hashed_password, nil)
      |> User.confirm_changeset(now)
      |> User.update_changeset(now)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, :all))
    |> Ecto.Multi.update_all(:auth_tokens, active_auth_tokens_query(user), set: [deleted_at: now])
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user}} -> {:ok, user}
      {:error, _, err, _} -> {:error, err}
    end
  end

  ## Auth tokens

  defp active_auth_tokens_query(%User{} = user), do: UserAuthToken |> where([t], t.user_id == ^user.id and is_nil(t.deleted_at))

  def list_auth_tokens(%User{} = current_user, now) do
    UserAuthToken
    |> where([t], t.user_id == ^current_user.id and is_nil(t.deleted_at) and (is_nil(t.expire_at) or t.expire_at > ^now))
    |> Repo.all()
  end

  def change_auth_token(%User{} = current_user, attrs \\ %{}) do
    %UserAuthToken{}
    |> UserAuthToken.create_changeset(%{
      name: attrs["name"],
      expire_at: attrs["expire_at"],
      user_id: current_user.id
    })
  end

  def create_auth_token(%User{} = current_user, now, attrs) do
    %UserAuthToken{}
    |> UserAuthToken.create_changeset(%{
      name: attrs["name"],
      expire_at:
        case attrs["expire_at"] do
          "hour" -> Timex.shift(now, hours: 1)
          "day" -> Timex.shift(now, days: 1)
          "month" -> Timex.shift(now, months: 1)
          _ -> nil
        end,
      user_id: current_user.id
    })
    |> Repo.insert()
  end

  def delete_auth_token(token_id, %User{} = current_user, now) do
    UserAuthToken
    |> where([t], t.id == ^token_id and t.user_id == ^current_user.id and is_nil(t.deleted_at))
    |> Repo.one()
    |> Result.from_nillable()
    |> Result.flat_map(fn token ->
      token
      |> UserAuthToken.delete_changeset(now)
      |> Repo.update()
    end)
  end

  ## Session

  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query) |> Result.from_nillable()
  end

  def get_user_by_auth_token(token_id, now) do
    UserAuthToken
    |> where([t], t.id == ^token_id and is_nil(t.deleted_at) and (is_nil(t.expire_at) or t.expire_at > ^now))
    |> Repo.one()
    |> Result.from_nillable()
    |> Result.flat_map(fn token ->
      token |> UserAuthToken.access_changeset(now) |> Repo.update()
      User |> Repo.get(token.user_id) |> Result.from_nillable()
    end)
  end

  def delete_session_token(token) do
    Repo.delete_all(UserToken.token_and_context_query(token, "session"))
    :ok
  end

  ## Confirmation

  def send_email_confirmation(%User{} = user, url_fun) when is_function(url_fun, 1) do
    if user.confirmed_at do
      {:error, :already_confirmed}
    else
      {encoded_token, user_token} = UserToken.build_email_token(user, "confirm_email")
      Repo.insert!(user_token)
      UserNotifier.send_email_confirmation(user, url_fun.(encoded_token))
    end
  end

  def confirm_user(%User{} = current_user, token, now) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "confirm_email"),
         %User{} = user <- Repo.one(query),
         :ok <- if(current_user.id == user.id, do: :ok, else: :error),
         {:ok, %{user: user}} <- Repo.transaction(confirm_user_multi(user, now)) do
      {:ok, user}
    else
      _ -> :error
    end
  end

  defp confirm_user_multi(user, now) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.confirm_changeset(user, now))
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, ["confirm_email"]))
  end

  ## Reset password

  def send_password_reset(%User{} = user, url_fun) when is_function(url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "reset_password")
    Repo.insert!(user_token)
    UserNotifier.send_password_reset(user, url_fun.(encoded_token))
  end

  def get_user_by_reset_password_token(token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "reset_password"),
         %User{} = user <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  def reset_user_password(user, attrs) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.password_changeset(user, attrs))
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, :all))
    |> Ecto.Multi.update_all(:auth_tokens, active_auth_tokens_query(user), set: [deleted_at: DateTime.utc_now()])
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user}} -> {:ok, user}
      {:error, :user, changeset, _} -> {:error, changeset}
    end
  end

  def get_user_organizations(%User{} = user) do
    if Azimutt.config(:global_organization) && Azimutt.config(:global_organization_alone) do
      user.members |> Enum.map(fn m -> m.organization end) |> Enum.filter(fn org -> org.id == Azimutt.config(:global_organization) end)
    else
      user.members |> Enum.map(fn m -> m.organization end) |> Enum.filter(fn org -> org.deleted_at == nil end)
    end
  end

  def get_user_default_organization(%User{} = user) do
    if Azimutt.config(:global_organization) do
      user.members
      |> Enum.map(fn m -> m.organization end)
      |> Enum.filter(fn org -> org.id == Azimutt.config(:global_organization) end)
      |> List.first() || get_user_personal_organization(user)
    else
      get_user_personal_organization(user)
    end
  end

  defp get_user_personal_organization(%User{} = user) do
    if user.profile && user.profile.team_organization_id do
      profile = user.profile |> Repo.preload(:team_organization)
      profile.team_organization
    else
      orgs = user.members |> Enum.map(fn m -> m.organization end)
      orgs |> Enum.filter(fn org -> org.is_personal == true end) |> List.first() || orgs |> List.first()
    end
  end
end
