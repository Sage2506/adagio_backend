class Api::V1::UsersPermissionsController < Api::V1::ApiController
  include Pagy::Method

  before_action :require_admin!, only: :index
  before_action :set_user, only: [ :show, :update ]
  before_action :require_view_access!, only: :show
  before_action :require_edit_access!, only: :update
  authorize_permission! "manage_other_users_permissions", only: :update

  def index
    pagy, users = pagy(:offset, User.order(:id))
    render json: {
      data: users.map { |user| { id: user.id, email: user.email, role: user.role } },
      links: pagy.urls_hash,
      pages: pagy.data_hash(data_keys: [ :series ])[:series].map { |item| item == :gap ? item : item.to_i },
      total: pagy.count
    }
  end

  def show
    granted_keys = @user.permission_keys
    render json: {
      id: @user.id, email: @user.email, role: @user.role,
      permissions: Permission.where(is_active: true).order(:category, :key).map do |permission|
        { key: permission.key, category: permission.category, granted: granted_keys.include?(permission.key) }
      end
    }
  end

  def update
    entries = params[:permissions]
    unless entries.is_a?(Array) && entries.all? { |entry|
      entry.is_a?(ActionController::Parameters) &&
        entry[:key].is_a?(String) && [ true, false ].include?(entry[:granted])
    }
      return render json: { error: "Invalid permissions" }, status: :unprocessable_entity
    end

    keys = entries.map { |entry| entry[:key] }
    permissions = Permission.where(key: keys, is_active: true).index_by(&:key)
    if keys.uniq.length != keys.length || permissions.length != keys.length
      return render json: { error: "Invalid or inactive permission keys" }, status: :unprocessable_entity
    end

    UserPermission.transaction do
      entries.each do |entry|
        grant = @user.user_permissions.find_or_initialize_by(permission: permissions.fetch(entry[:key]))
        grant.update!(granted: entry[:granted])
      end
    end
    show
  end

  private

  def set_user
    @user = User.find(params[:user_id])
  end

  def require_admin!
    return if @current_user.admin? || @current_user.super_admin?

    forbidden
  end

  def require_view_access!
    return if @current_user == @user || @current_user.admin? || @current_user.super_admin?

    forbidden
  end

  def require_edit_access!
    return if @current_user.super_admin? || (@current_user.admin? && @user.user? && @current_user != @user)

    forbidden
  end

  def forbidden
    render json: { error: "forbidden", permission: "manage_other_users_permissions" }, status: :forbidden
  end
end
