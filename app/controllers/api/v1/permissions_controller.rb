class Api::V1::PermissionsController < Api::V1::ApiController
  before_action :require_super_admin!, only: [ :create, :destroy ]
  before_action :require_admin!, only: :index
  authorize_permission! "create_permission", only: :create
  authorize_permission! "deactivate_permission", only: :destroy

  def index
    render json: Permission.where(is_active: true).order(:category, :key)
  end

  def create
    permission = Permission.new(params.require(:permission).permit(:key, :name, :category))
    if permission.save
      render json: permission, status: :created
    else
      render json: { errors: permission.errors.to_hash(true) }, status: :unprocessable_entity
    end
  end

  def destroy
    permission = Permission.find_by!(key: params[:key], is_active: true)
    permission.update!(is_active: false)
    head :no_content
  end

  private

  def require_admin!
    return if @current_user.admin? || @current_user.super_admin?

    render json: { error: "forbidden", permission: "manage_other_users_permissions" }, status: :forbidden
  end

  def require_super_admin!
    return if @current_user.super_admin?

    key = action_name == "create" ? "create_permission" : "deactivate_permission"
    render json: { error: "forbidden", permission: key }, status: :forbidden
  end
end
