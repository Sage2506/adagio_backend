class Api::V1::AuthController < ApplicationController
  skip_before_action :authenticate_request!, only: [ :login, :logout, :refresh, :complete_new_password, :forgot_password, :confirm_forgot_password ]

  # POST /auth/login
  def login
    email = params.dig(:user, :email) || params[:email]
    password = params.dig(:user, :password) || params[:password]
    remember_me = parse_boolean(params.dig(:user, :remember_me) || params[:remember_me])

    auth_response = CognitoAuth.authenticate(email, password)

    if auth_response[:challenge] == "NEW_PASSWORD_REQUIRED"
      render json: { challenge: "NEW_PASSWORD_REQUIRED", session: auth_response[:session] }, status: :ok
    elsif auth_response[:success]
      set_jwt_cookie(auth_response[:tokens][:id_token])
      set_refresh_token_cookie(auth_response[:tokens][:refresh_token], remember_me: remember_me)
      render json: { success: true }
    else
      error_message = auth_response.is_a?(Aws::CognitoIdentityProvider::Errors::ServiceError) ?
                      auth_response.message :
                      auth_response[:error]
      render json: { error: error_message, code: auth_response[:code] }, status: :unauthorized
    end
  end

  def complete_new_password
    unless [ params[:email], params[:session], params[:new_password] ].all? { |value| value.is_a?(String) && value.present? }
      return render json: { error: "Email, session and new password are required" }, status: :unprocessable_entity
    end
    result = CognitoAuth.admin_respond_to_auth_challenge(email: params[:email], session: params[:session], new_password: params[:new_password])
    if result[:success]
      set_jwt_cookie(result[:tokens][:id_token])
      set_refresh_token_cookie(result[:tokens][:refresh_token])
      render json: { success: true }
    elsif result[:code] == "NotAuthorizedException" ||
        (result[:code] == "InvalidParameterException" && result[:error].to_s.match?(/session/i))
      render json: { error: "challenge_expired" }, status: :unauthorized
    else
      render json: { error: result[:error], code: result[:code] }, status: :unprocessable_entity
    end
  end

  def forgot_password
    unless params[:email].is_a?(String) && params[:email].present?
      Rails.logger.warn("Cognito forgot_password received invalid email")
      return render json: { success: true }
    end
    result = CognitoAuth.forgot_password(email: params[:email])
    Rails.logger.warn("Cognito forgot_password failed: #{result[:code]}") unless result[:success]
    render json: { success: true }
  end

  def confirm_forgot_password
    unless [ params[:email], params[:code], params[:new_password] ].all? { |value| value.is_a?(String) && value.present? }
      return render json: { error: "Email, code and new password are required" }, status: :unprocessable_entity
    end
    result = CognitoAuth.confirm_forgot_password(email: params[:email], code: params[:code], new_password: params[:new_password])
    if result[:success]
      render json: { success: true }
    elsif %w[CodeMismatchException ExpiredCodeException].include?(result[:code])
      render json: { error: "invalid_code" }, status: :unprocessable_entity
    else
      render json: { error: result[:error], code: result[:code] }, status: :unprocessable_entity
    end
  end

  # POST /auth/refresh
  def refresh
    refresh_token = cookies[:refresh_token]
    return render json: { error: "Refresh token missing" }, status: :unauthorized if refresh_token.blank?

    auth_response = CognitoAuth.refresh(refresh_token)

    if auth_response[:success]
      set_jwt_cookie(auth_response[:tokens][:id_token])
      set_refresh_token_cookie(auth_response[:tokens][:refresh_token])
      render json: { success: true }
    else
      cookies.delete(:jwt, **cookie_options)
      cookies.delete(:refresh_token, **cookie_options)
      render json: { error: auth_response[:error] || "Session expired" }, status: :unauthorized
    end
  end

  # DELETE /auth/logout
  def logout
    cookies.delete(:jwt, **cookie_options)
    cookies.delete(:refresh_token, **cookie_options)
    head :no_content
  end

  # GET /auth/me
  def me
    granted_keys = @current_user.permission_keys
    render json: {
      email: @current_user.email,
      role: @current_user.role,
      permissions: Permission.where(is_active: true).order(:category, :key).map do |permission|
        { key: permission.key, category: permission.category, granted: granted_keys.include?(permission.key) }
      end
    }
  end

  private

  def set_jwt_cookie(token)
    cookies[:jwt] = { value: token, expires: 1.hour.from_now, **cookie_options }
  end

  def set_refresh_token_cookie(token, remember_me: false)
    expires_at = remember_me ? 30.days.from_now : 1.hour.from_now
    cookies[:refresh_token] = { value: token, expires: expires_at, **cookie_options }
  end

  def parse_boolean(value)
    ActiveModel::Type::Boolean.new.cast(value)
  end

  def cookie_options
    {
      httponly: true,
      secure: Rails.env.production?,
      same_site: :lax,
      path: "/"
    }
  end
end
