defmodule Azimutt.Organizations do
  @moduledoc "The Organizations context."
  require Logger
  import Ecto.Query, warn: false
  alias Azimutt.Accounts.User
  alias Azimutt.Accounts.UserNotifier
  alias Azimutt.CleverCloud
  alias Azimutt.Heroku
  alias Azimutt.Organizations.Organization
  alias Azimutt.Organizations.OrganizationInvitation
  alias Azimutt.Organizations.OrganizationMember
  alias Azimutt.Organizations.OrganizationPlan
  alias Azimutt.Projects.Project
  alias Azimutt.Projects.ProjectToken
  alias Azimutt.Repo
  alias Azimutt.Services.StripeSrv
  alias Azimutt.Tracking
  alias Azimutt.Utils.Enumx
  alias Azimutt.Utils.Result
  alias Azimutt.Utils.Uuid

  def get_organization(id, %User{} = current_user) do
    Organization
    |> join(:inner, [o], om in OrganizationMember, on: om.organization_id == o.id)
    |> where([o, om], om.user_id == ^current_user.id and o.id == ^id and is_nil(o.deleted_at))
    # TODO: can filter preloaded projects? (ignore local projects not owned by the current_user)
    |> preload([:invitations, :projects, :created_by, :updated_by, :clever_cloud_resource, :heroku_resource, members: [:user, :created_by, :updated_by]])
    |> Repo.one()
    |> Result.from_nillable()
    |> Result.tap(fn org -> if org.plan == nil, do: validate_organization_plan(org) end)
  end

  # /!\ should be only used in stripe_handler.ex
  def get_organization_by_customer(customer_id) do
    Organization
    |> where([o], o.stripe_customer_id == ^customer_id)
    |> preload([:created_by, :clever_cloud_resource, :heroku_resource])
    |> Repo.one()
    |> Result.from_nillable()
  end

  def list_organizations(%User{} = current_user) do
    Organization
    |> join(:inner, [o], om in OrganizationMember, on: om.organization_id == o.id)
    |> where([o, om], om.user_id == ^current_user.id and is_nil(o.deleted_at))
    |> preload([:invitations, :members, :projects, :clever_cloud_resource, :heroku_resource])
    |> Repo.all()
    |> Enum.map(fn org ->
      if org.plan == nil, do: validate_organization_plan(org)
      org
    end)
  end

  def create_personal_organization(%User{} = current_user) do
    %Organization{}
    |> Repo.preload(:members)
    |> Organization.create_personal_changeset(current_user)
    |> Ecto.Changeset.put_assoc(:members, [OrganizationMember.creator_changeset(current_user)])
    |> Repo.insert()
    # no transaction here: this always runs inside the `register_user` Ecto.Multi, which already rolls back on error.
    # a nested `Repo.transaction` would make `Repo.rollback` unwind the whole Multi and break its error handling
    |> Result.flat_map(fn orga -> create_stripe_customer_if_configured(orga, current_user) end)
  end

  def create_non_personal_organization(attrs, %User{} = current_user) do
    %Organization{}
    |> Repo.preload(:members)
    |> Organization.create_non_personal_changeset(current_user, attrs)
    |> Ecto.Changeset.put_assoc(:members, [OrganizationMember.creator_changeset(current_user)])
    |> insert_with_stripe_customer(current_user)
  end

  # create the organization and its Stripe customer in a single transaction:
  # we don't want organizations without a Stripe customer, so a Stripe failure rolls back the organization creation
  defp insert_with_stripe_customer(%Ecto.Changeset{} = changeset, %User{} = current_user) do
    Repo.transaction(fn ->
      with {:ok, orga} <- Repo.insert(changeset),
           {:ok, orga} <- create_stripe_customer_if_configured(orga, current_user) do
        orga
      else
        {:error, err} -> Repo.rollback(err)
      end
    end)
  end

  # the error is tagged `{:stripe, message}` so callers can tell it apart from a changeset error and show a clear message
  defp create_stripe_customer_if_configured(%Organization{} = orga, %User{} = current_user) do
    if StripeSrv.stripe_configured?() do
      create_stripe_customer(orga, current_user)
      |> Result.map_error(fn err -> {:stripe, StripeSrv.report_error("Can't create Stripe customer for organization #{orga.name} (#{orga.id})", err)} end)
    else
      {:ok, orga}
    end
  end

  def create_stripe_customer(%Organization{} = organization, %User{} = current_user) do
    if organization.stripe_customer_id == nil do
      StripeSrv.create_customer(
        organization.id,
        organization.name,
        current_user.email,
        organization.description,
        organization.is_personal,
        current_user.name,
        current_user.email
      )
      |> Result.flat_map(fn customer ->
        organization
        |> Organization.add_stripe_customer_changeset(customer)
        |> Repo.update()
      end)
    else
      {:error, "Stripe customer already set for organization #{organization.name} (#{organization.id})"}
    end
  end

  def update_organization(attrs, %Organization{} = organization, %User{} = current_user) do
    organization
    |> Organization.update_changeset(attrs, current_user)
    |> Repo.update()
  end

  # Organization members

  def has_member?(%Organization{} = organization, %User{} = current_user), do: has_member?(organization.id, current_user)

  def has_member?(organization_id, %User{} = current_user) do
    Uuid.valid?(organization_id) && organization_id |> member_query(current_user) |> Repo.exists?()
  end

  defp member_query(organization_id, %User{} = current_user) do
    OrganizationMember
    |> where([om], om.organization_id == ^organization_id and om.user_id == ^current_user.id)
  end

  @doc "Same as `writer?` but reads the role from the database, so `members` don't need to be loaded."
  def has_writer?(%Organization{} = organization, %User{} = current_user) do
    OrganizationMember
    |> where([om], om.organization_id == ^organization.id and om.user_id == ^current_user.id and om.role in ^OrganizationMember.write_roles())
    |> Repo.exists?()
  end

  @doc "Same as `owner?` but reads the role from the database, so `members` don't need to be loaded."
  def has_owner?(%Organization{} = organization, %User{} = current_user) do
    OrganizationMember
    |> where([om], om.organization_id == ^organization.id and om.user_id == ^current_user.id and om.role == ^OrganizationMember.owner())
    |> Repo.exists?()
  end

  def count_member(%Organization{} = organization) do
    OrganizationMember
    |> where([om], om.organization_id == ^organization.id)
    |> Repo.aggregate(:count, :user_id)
  end

  def owner?(%Organization{} = organization, %User{} = user) do
    organization.members
    |> Enum.find(fn m -> m.user_id == user.id end)
    |> Result.from_nillable()
    |> Result.map(fn m -> m.role == OrganizationMember.owner() end)
    |> Result.or_else(false)
  end

  def writer?(%Organization{} = organization, %User{} = user) do
    organization.members
    |> Enum.find(fn m -> m.user_id == user.id end)
    |> Result.from_nillable()
    |> Result.map(fn m -> m.role == OrganizationMember.owner() || m.role == OrganizationMember.writer() end)
    |> Result.or_else(false)
  end

  def set_member_role(%Organization{} = organization, user_id, role, now, current_user) do
    with {:ok, %OrganizationMember{} = member} <- organization.members |> Enum.filter(fn m -> m.user.id == user_id end) |> Enumx.one(),
         do: keep_an_owner(organization, member, role, fn -> member |> OrganizationMember.update_role_changeset(role, now, current_user) |> Repo.update() end)
  end

  def remove_member(%Organization{} = organization, user_id) do
    with {:ok, %OrganizationMember{} = member} <- organization.members |> Enum.filter(fn m -> m.user.id == user_id end) |> Enumx.one(),
         {:ok, _} <- keep_an_owner(organization, member, nil, fn -> Repo.delete(member) end),
         do: {:ok, member}
  end

  # an organization without owner can't be managed anymore, lock owners to handle concurrent changes
  defp keep_an_owner(%Organization{} = organization, %OrganizationMember{} = member, new_role, change) do
    Repo.transaction(fn ->
      owners =
        OrganizationMember
        |> where([om], om.organization_id == ^organization.id and om.role == ^OrganizationMember.owner())
        |> lock("FOR UPDATE")
        |> select([om], om.user_id)
        |> Repo.all()

      if owners == [member.user_id] && new_role != "owner" do
        Repo.rollback(:last_owner)
      else
        change.() |> Result.fold(fn err -> Repo.rollback(err) end, fn res -> res end)
      end
    end)
  end

  # Organization invitations

  def get_organization_invitation(id) do
    OrganizationInvitation
    |> where([oi], oi.id == ^id)
    |> preload([:created_by, :answered_by, organization: [:members, :clever_cloud_resource, :heroku_resource]])
    |> Repo.one()
    |> Result.from_nillable()
  end

  def get_user_organization_invitation(%User{} = user, %Organization{} = organization, now) do
    OrganizationInvitation
    |> where(
      [oi],
      oi.sent_to == ^user.email and oi.organization_id == ^organization.id and oi.expire_at > ^now and is_nil(oi.cancel_at) and
        is_nil(oi.accepted_at) and is_nil(oi.refused_at)
    )
    |> preload(organization: [:clever_cloud_resource, :heroku_resource])
    |> Repo.one()
  end

  @doc "Get an invitation only if it can still be accepted."
  def get_pending_invitation(id, now) do
    if is_binary(id) && Uuid.valid?(id) do
      pending_invitations_query(now) |> where([oi], oi.id == ^id) |> Repo.one() |> Result.from_nillable()
    else
      {:error, :not_found}
    end
  end

  def has_pending_invitation?(email, now) when is_binary(email), do: pending_invitations_query(now) |> where([oi], oi.sent_to == ^email) |> Repo.exists?()
  def has_pending_invitation?(_email, _now), do: false

  defp pending_invitations_query(now) do
    OrganizationInvitation
    |> join(:inner, [oi], o in Organization, on: o.id == oi.organization_id and is_nil(o.deleted_at))
    |> where([oi], oi.expire_at > ^now and is_nil(oi.cancel_at) and is_nil(oi.accepted_at) and is_nil(oi.refused_at))
  end

  def create_organization_invitation(attrs, url_fun, organization_id, current_user, now) when is_function(url_fun, 1) do
    %OrganizationInvitation{}
    |> OrganizationInvitation.create_changeset(attrs, organization_id, current_user, Timex.shift(now, days: 7))
    |> Repo.insert()
    |> case do
      {:ok, organization_invitation} ->
        with {:ok, i} <- get_organization_invitation(organization_invitation.id),
             do: UserNotifier.send_organization_invitation(i, i.organization, i.created_by, url_fun.(i.id))

        {:ok, organization_invitation}

      error ->
        error
    end
  end

  def accept_organization_invitation(id, %User{} = current_user, now) do
    {:ok, invitation} = get_organization_invitation(id)

    error = has_error(invitation, current_user, now)

    if error === false do
      Ecto.Multi.new()
      |> Ecto.Multi.insert(:add_member, OrganizationMember.new_member_changeset(invitation.organization_id, current_user, invitation.role))
      |> Ecto.Multi.update(:accept_invitation, OrganizationInvitation.accept_changeset(invitation, current_user, now))
      |> Repo.transaction()
      |> case do
        {:ok, _} ->
          {:ok, invitation}

        {:error, :add_member, changeset, _} ->
          {:error, changeset}

        {:error, :accept_invitation, changeset, _} ->
          {:error, changeset}
      end
    else
      {:error, error}
    end
  end

  def refuse_organization_invitation(id, %User{} = current_user, now) do
    {:ok, invitation} = get_organization_invitation(id)
    error = has_error(invitation, current_user, now)

    if error === false do
      Ecto.Multi.new()
      |> Ecto.Multi.update(:refuse_invitation, OrganizationInvitation.refuse_changeset(invitation, current_user, now))
      |> Repo.transaction()
      |> case do
        {:ok, _} ->
          {:ok, invitation}

        {:error, :refuse_invitation, changeset, _} ->
          {:error, changeset}
      end
    else
      {:error, error}
    end
  end

  defp has_error(%OrganizationInvitation{} = invitation, %User{} = current_user, now) do
    cond do
      invitation.sent_to != current_user.email -> "email_not_matching"
      invitation.cancel_at != nil -> "already_canceled"
      invitation.accepted_at != nil -> "already_accepted"
      invitation.refused_at != nil -> "already_refused"
      invitation_expired?(invitation, now) -> "already_expired"
      true -> false
    end
  end

  @doc "Seats of the organization, `nil` means no limit."
  def allowed_seats(%Organization{} = organization, %OrganizationPlan{} = plan) do
    # without Stripe no one can buy seats, so when people can't register by themselves, allow to invite all the users of the plan
    if Azimutt.config(:disable_registration) && organization.plan_status in [nil, "no_stripe"] do
      Azimutt.features().users[plan.id]
    else
      organization.plan_seats
    end
  end

  @doc "Invitations that are not answered. When they are needed to register, expired ones are ignored as they don't work anymore."
  def pending_invitations(%Organization{} = organization, now) do
    organization.invitations
    |> Enum.filter(fn invitation -> invitation.accepted_at == nil and invitation.cancel_at == nil and invitation.refused_at == nil end)
    |> Enum.reject(fn invitation -> Azimutt.config(:disable_registration) && invitation_expired?(invitation, now) end)
  end

  @doc """
  When the registration is disabled, an invitation allows to create an account, so the limits of the plan have to be checked.

  The organization is locked and reloaded: parallel requests (invite or accept) can't exceed the limits, and its seats are up to date.
  """
  def create_limited_invitation(attrs, url_fun, %Organization{} = organization, %OrganizationPlan{} = plan, %User{} = current_user, now) do
    if Azimutt.config(:disable_registration) do
      Repo.transaction(fn ->
        Organization |> where([o], o.id == ^organization.id) |> lock("FOR UPDATE") |> Repo.one()

        with {:ok, fresh} <- get_organization(organization.id, current_user),
             true <- seat_left?(fresh, plan, now) || {:error, :no_seat_left},
             {:ok, invitation} <- create_organization_invitation(attrs, url_fun, organization.id, current_user, now) do
          invitation
        else
          {:error, err} -> Repo.rollback(err)
        end
      end)
    else
      create_organization_invitation(attrs, url_fun, organization.id, current_user, now)
    end
  end

  defp seat_left?(%Organization{} = organization, %OrganizationPlan{} = plan, now) do
    seats = allowed_seats(organization, plan)
    !organization.is_personal && (seats == nil || length(organization.members) + length(pending_invitations(organization, now)) < seats)
  end

  @doc "Invitations work until the end of their last day, but until the exact time when they are needed to register."
  def invitation_expired?(%OrganizationInvitation{} = invitation, now) do
    if Azimutt.config(:disable_registration) do
      DateTime.compare(invitation.expire_at, now) != :gt
    else
      Date.compare(invitation.expire_at, now) == :lt
    end
  end

  def cancel_organization_invitation(id, %Organization{} = organization, %User{} = current_user, now) do
    {:ok, invitation} = get_organization_invitation(id)

    # rights are checked on `organization`, so the invitation must be from it
    if invitation.organization_id == organization.id do
      Ecto.Multi.new()
      |> Ecto.Multi.update(:cancel_invitation, OrganizationInvitation.cancel_changeset(invitation, current_user, now))
      |> Repo.transaction()
      |> case do
        {:ok, _} ->
          {:ok, invitation}

        {:error, :cancel_invitation, changeset, _} ->
          {:error, changeset}
      end
    else
      {:error, :not_allowed}
    end
  end

  def delete_organization(%Organization{} = organization, now) do
    # TODO decide between soft and hard delete of organization, if hard, add tracking events
    ProjectToken
    |> join(:inner, [pt], p in Project, on: pt.project_id == p.id)
    |> where([_, p], p.organization_id == ^organization.id)
    |> Repo.delete_all()

    Project
    |> where([p], p.organization_id == ^organization.id)
    |> Repo.delete_all()

    organization
    |> Organization.delete_changeset(now)
    |> Repo.update()
  end

  def get_subscriptions(%Organization{} = organization) do
    StripeSrv.get_subscriptions(organization.stripe_customer_id)
    |> Result.map(fn subs -> subs.data |> Enum.map(fn sub -> subscription_to_hash(sub) end) end)
  end

  def allow_table_color(%Organization{} = organization, tweet_url) when is_binary(tweet_url) do
    organization
    |> Organization.allow_table_color_changeset(tweet_url)
    |> Repo.update()
  end

  def use_free_trial(%Organization{} = organization, now) do
    organization |> Organization.free_trial_changeset(now) |> Repo.update()
  end

  def get_organization_plan(%Organization{} = organization, maybe_current_user) do
    plans = Azimutt.config(:instance_plans) || ["free"]

    if organization.plan == nil || Date.compare(organization.plan_validated, Timex.shift(DateTime.utc_now(), days: -1)) == :lt do
      validate_organization_plan(organization)
    else
      {:ok, organization.plan}
    end
    |> Result.map(fn plan -> OrganizationPlan.build(if(plans |> Enum.member?(plan), do: plan, else: "free") |> String.to_atom()) end)
    |> Result.map(fn plan -> organization_overrides(organization, plan) end)
    |> Result.map(fn plan -> streak_overrides(maybe_current_user, plan) end)
  end

  defp organization_overrides(%Organization{} = organization, %OrganizationPlan{} = plan) do
    if organization.data != nil && Azimutt.config(:plan_overrides) do
      plan
      |> override_bool(organization.data, :colors, :allow_colors)
      |> override_bool(organization.data, :aml, :allow_aml)
      |> override_bool(organization.data, :schema_export, :allow_schema_export)
      |> override_bool(organization.data, :ai, :allow_ai)
      |> override_string(organization.data, :analysis, :allow_analysis)
      |> override_bool(organization.data, :project_export, :allow_project_export)
      |> override_int(organization.data, :projects, :allowed_projects)
      |> override_int(organization.data, :project_dbs, :allowed_project_dbs)
      |> override_int(organization.data, :project_layouts, :allowed_project_layouts)
      |> override_int(organization.data, :layout_tables, :allowed_layout_tables)
      |> override_int(organization.data, :project_doc, :allowed_project_doc)
      |> override_bool(organization.data, :project_share, :allow_project_share)
    else
      plan
    end
  end

  defp override_int(%OrganizationPlan{} = plan, %Organization.Data{} = data, plan_key, data_key),
    do: if(Map.fetch!(data, data_key) != nil, do: plan |> Map.put(plan_key, best_limit(Map.fetch!(plan, plan_key), Map.fetch!(data, data_key))), else: plan)

  defp override_bool(%OrganizationPlan{} = plan, %Organization.Data{} = data, plan_key, data_key),
    do: if(Map.fetch!(data, data_key), do: plan |> Map.put(plan_key, true), else: plan)

  defp override_string(%OrganizationPlan{} = plan, %Organization.Data{} = data, plan_key, data_key),
    do: if(Map.fetch!(data, data_key), do: plan |> Map.put(plan_key, Map.fetch!(data, data_key)), else: plan)

  defp streak_overrides(%User{} = maybe_current_user, %OrganizationPlan{} = plan) do
    streak = Tracking.get_streak(maybe_current_user) |> Result.or_else(0)

    Azimutt.streak()
    |> Enum.reduce(%{plan | streak: streak}, fn step, plan ->
      if streak >= step.goal do
        plan |> Map.put(step.feature, step.limit)
      else
        plan
      end
    end)
  end

  defp streak_overrides(maybe_current_user, %OrganizationPlan{} = plan) when is_nil(maybe_current_user), do: plan

  def validate_organization_plan(%Organization{} = organization) do
    cond do
      organization.clever_cloud_resource -> validate_clever_cloud_plan(organization.clever_cloud_resource)
      organization.heroku_resource -> validate_heroku_plan(organization.heroku_resource)
      organization.stripe_customer_id && StripeSrv.stripe_configured?() -> validate_stripe_plan(organization.stripe_customer_id)
      true -> validate_default_plan()
    end
    |> Result.tap(fn validated -> organization |> Organization.validate_plan_changeset(validated, DateTime.utc_now()) |> Repo.update() end)
    |> Result.map(fn validated -> validated.plan end)
  end

  def validate_clever_cloud_plan(%CleverCloud.Resource{} = resource) do
    {plan, seats} =
      if resource.plan do
        seats = resource.plan |> String.split("-") |> Enum.at(1, "1") |> String.to_integer()

        cond do
          resource.plan |> String.starts_with?("solo") -> {"solo", seats}
          resource.plan |> String.starts_with?("team") -> {"team", seats}
          resource.plan |> String.starts_with?("enterprise") -> {"enterprise", seats}
          resource.plan |> String.starts_with?("pro") -> {"pro", seats}
          true -> {"free", 1}
        end
      else
        {"free", 1}
      end

    {:ok, %{plan: plan, plan_freq: "monthly", plan_status: "manual", plan_seats: seats}}
  end

  def validate_heroku_plan(%Heroku.Resource{} = resource) do
    {plan, seats} =
      if resource.plan do
        seats = resource.plan |> String.split("-") |> Enum.at(1, "1") |> String.to_integer()

        cond do
          resource.plan |> String.starts_with?("solo") -> {"solo", seats}
          resource.plan |> String.starts_with?("team") -> {"team", seats}
          resource.plan |> String.starts_with?("enterprise") || resource.plan == "test" -> {"enterprise", seats}
          resource.plan |> String.starts_with?("pro") -> {"pro", seats}
          true -> {"free", 1}
        end
      else
        {"free", 1}
      end

    {:ok, %{plan: plan, plan_freq: "monthly", plan_status: "manual", plan_seats: seats}}
  end

  # credo:disable-for-lines:20 Credo.Check.Refactor.Nesting
  defp validate_stripe_plan(customer_id) do
    StripeSrv.get_subscriptions(customer_id)
    |> Result.map(fn subs ->
      if length(subs.data) > 0 do
        sub = subscription_to_hash(hd(subs.data))
        {plan, freq} = StripeSrv.get_plan(sub.product, sub.price)

        if ["trialing", "active", "past_due", "unpaid"] |> Enum.member?(sub.status) do
          if plan == "enterprise" do
            %{plan: plan, plan_freq: freq, plan_status: sub.status, plan_seats: sub.metadata.seats || sub.quantity}
          else
            %{plan: plan, plan_freq: freq, plan_status: sub.status, plan_seats: sub.metadata.seats || sub.quantity}
          end
        else
          %{plan: "free", plan_freq: freq, plan_status: sub.status, plan_seats: 1}
        end
      else
        %{plan: "free", plan_freq: "monthly", plan_status: "no_subscription", plan_seats: 1}
      end
    end)
  end

  def validate_default_plan do
    plan = Azimutt.config(:organization_default_plan) || "free"
    {:ok, %{plan: plan, plan_freq: "monthly", plan_status: "no_stripe", plan_seats: 1}}
  end

  defp best_limit(a, b) do
    cond do
      a == nil || b == nil -> nil
      is_integer(a) && is_integer(b) -> max(a, b)
      is_integer(a) -> a
      is_integer(b) -> b
    end
  end

  defp subscription_to_hash(sub) do
    %{
      id: sub.id,
      customer: sub.customer,
      status: sub.status,
      promotion_code: sub.promotion_code,
      price: sub.plan.id,
      product: sub.plan.product,
      freq: sub.plan.interval,
      quantity: sub.quantity,
      metadata: %{
        seats: if(is_binary(sub.metadata["seats"]), do: String.to_integer(sub.metadata["seats"]), else: nil),
        projects: if(is_binary(sub.metadata["projects"]), do: String.to_integer(sub.metadata["projects"]), else: nil),
        databases: if(is_binary(sub.metadata["databases"]), do: String.to_integer(sub.metadata["databases"]), else: nil)
      },
      cancel_at: if(sub.cancel_at != nil, do: DateTime.from_unix!(sub.cancel_at), else: nil),
      created: DateTime.from_unix!(sub.created)
    }
  end
end
