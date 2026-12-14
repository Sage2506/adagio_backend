class Api::V1::UsersController < ApplicationController
  include Pagy::Method
  # Security fix: clients must authenticate user mutations.
  before_action :authenticate_request!
  before_action :set_user, only: [ :show, :destroy, :reset_password ]
  authorize_permission! "manage_other_users_permissions", only: [ :create, :paginated, :reset_password, :reconcile, :cognito_orphans ]

  # GET /users
  def index
    @users = User.all
    render json: @users, status: :ok
  end

  def paginated
    pagy, users = pagy(:offset, User.order(:id))
    render json: {
      data: users.map { |user| user.as_json(only: [ :id, :name, :last_name, :email, :phone_number, :role ]) },
      links: pagy.urls_hash,
      pages: pagy.data_hash(data_keys: [ :series ])[:series].map { |item| item == :gap ? item : item.to_i },
      total: pagy.count
    }
  end

  # GET /users/{email}

  def show
    render json: @user, status: :ok
  end

  # POST /users/{email}
  def create
    attributes = lifecycle_params
    return unless valid_lifecycle_params?(attributes)
    temporary_password = params[:temporary_password] || params.dig(:user, :temporary_password)
    return render json: { error: "Temporary password is required" }, status: :unprocessable_entity if temporary_password.blank?

    result = CognitoAuth.admin_create_user(email: attributes[:email], temporary_password: temporary_password,
      name: attributes[:name], last_name: attributes[:last_name], phone_number: attributes[:phone_number])
    return render json: { error: result[:error], code: result[:code] }, status: :unprocessable_entity unless result[:success]

    begin
      user = User.create!(attributes.to_h.merge(password: SecureRandom.base58(48)))
      render json: user.as_json(except: :password_digest), status: :created
    rescue ActiveRecord::RecordInvalid => e
      rollback = CognitoAuth.admin_delete_user(email: attributes[:email])
      unless rollback[:success]
        Rails.logger.error("Cognito user rollback failed: #{rollback[:code]}")
        return render json: { error: "User validation failed and Cognito rollback failed; reconciliation required", errors: e.record.errors.full_messages }, status: :bad_gateway
      end
      render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def reset_password
    result = CognitoAuth.admin_reset_user_password(email: @user.email)
    if result[:success]
      render json: { success: true }
    else
      render json: { error: result[:error], code: result[:code] }, status: :unprocessable_entity
    end
  end

  def reconcile
    attributes = lifecycle_params
    return unless valid_lifecycle_params?(attributes)
    return render json: { error: "email_already_exists" }, status: :conflict if User.exists?(email: attributes[:email])

    email = attributes[:email].to_s
    return render json: { error: "Invalid email" }, status: :unprocessable_entity unless URI::MailTo::EMAIL_REGEXP.match?(email)
    escaped_email = email.gsub("\\", "\\\\\\\\").gsub('"', '\\"')
    result = CognitoAuth.list_users(filter: "email = \"#{escaped_email}\"")
    return render json: { error: result[:error] }, status: :bad_gateway unless result[:success]
    return render json: { error: "user_not_found" }, status: :not_found unless result[:users].any? { |user| user[:email]&.casecmp?(email) }

    user = User.create!(attributes.to_h.merge(password: SecureRandom.base58(48)))
    render json: user.as_json(except: :password_digest), status: :created
  rescue ActiveRecord::RecordInvalid => e
    render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
  end

  def cognito_orphans
    result = CognitoAuth.list_all_users
    return render json: { error: result[:error] }, status: :bad_gateway unless result[:success]

    emails = User.pluck(:email).compact.map(&:downcase).to_set
    render json: result[:users].reject { |user| user[:email].present? && emails.include?(user[:email].downcase) }
  end
  # PUT /users/{email}
  def update
    unless @user.update(user_params)
      render json: { errors: @user.errors.full_messages },
        status: :unprocessable_entity
    end
  end

  # DELETE /users/{email}
  def destroy
    @user.is_active = false
    @user.save
  end

  private
    def lifecycle_params
      source = params[:user].is_a?(ActionController::Parameters) ? params[:user] : params
      source.permit(:email, :name, :last_name, :phone_number, :role).tap do |attributes|
        attributes[:role] = "user" if attributes[:role].blank?
      end
    end

    def valid_lifecycle_params?(attributes)
      unless %w[user admin].include?(attributes[:role])
        render json: { error: "Invalid role" }, status: :unprocessable_entity
        return false
      end
      if attributes[:name].blank? || attributes[:last_name].blank?
        render json: { error: "Name and last name are required" }, status: :unprocessable_entity
        return false
      end
      true
    end

    def set_user
      @user = User.find(params[:id])
    end

    def user_params
      params.require(:user).permit(:email, :name, :last_name, :password)
    end
end
