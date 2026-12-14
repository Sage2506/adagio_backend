# app/services/cognito_auth.rb
require "aws-sdk-cognitoidentityprovider"
require "jwt"
class CognitoAuth
  def self.calculate_secret_hash(email)
    client_id = Rails.application.credentials.aws[:cognito_client_id]
    client_secret = Rails.application.credentials.aws[:cognito_client_secret]
    # This is the EXACT format Cognito expects:
    OpenSSL::HMAC.base64digest(
      OpenSSL::Digest.new("sha256"),
      client_secret,
      "#{email}#{client_id}"
    )
  end

  def self.authenticate(email, password)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )

    begin
      response = client.initiate_auth(
        auth_flow: "USER_PASSWORD_AUTH",
        client_id: Rails.application.credentials.aws[:cognito_client_id],
        auth_parameters: {
          "USERNAME" => email,
          "PASSWORD" => password,
          "SECRET_HASH" => calculate_secret_hash(email)
        }
      )

      if response.challenge_name
        handle_challenge(response, email)
      elsif response.authentication_result
        {
          success: true,
          tokens: {
            id_token: response.authentication_result.id_token,
            access_token: response.authentication_result.access_token,
            refresh_token: response.authentication_result.refresh_token
          }
        }
      end

    rescue Aws::CognitoIdentityProvider::Errors::NotAuthorizedException
      { error: "Invalid email or password", code: "NotAuthorized" }
    rescue Aws::CognitoIdentityProvider::Errors::UserNotConfirmedException
      { error: "Email not verified", code: "UserNotConfirmed" }
    rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
      { error: e.message, code: e.code }
    end
  end

  def self.refresh(refresh_token)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )

    begin
      response = client.initiate_auth(
        auth_flow: "REFRESH_TOKEN_AUTH",
        client_id: Rails.application.credentials.aws[:cognito_client_id],
        auth_parameters: {
          "REFRESH_TOKEN" => refresh_token
        }
      )

      if response.authentication_result
        {
          success: true,
          tokens: {
            id_token: response.authentication_result.id_token,
            access_token: response.authentication_result.access_token,
            refresh_token: response.authentication_result.refresh_token || refresh_token
          }
        }
      else
        { error: "Unable to refresh token", code: "RefreshFailed" }
      end
    rescue Aws::CognitoIdentityProvider::Errors::NotAuthorizedException
      { error: "Refresh token expired or invalid", code: "NotAuthorized" }
    rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
      { error: e.message, code: e.code }
    end
  end

  def self.admin_create_user(email:, temporary_password:, name: nil, last_name: nil, phone_number: nil)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    attributes = { "email" => email, "given_name" => name, "family_name" => last_name, "phone_number" => phone_number }
    client.admin_create_user(
      user_pool_id: Rails.application.credentials.aws[:cognito_user_pool_id],
      username: email,
      temporary_password: temporary_password,
      desired_delivery_mediums: [ "EMAIL" ],
      user_attributes: attributes.filter_map { |key, value| { name: key, value: value } if value.present? }
    )
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::UsernameExistsException
    { success: false, error: "email_already_exists", code: "email_already_exists" }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.admin_delete_user(email:)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    client.admin_delete_user(user_pool_id: Rails.application.credentials.aws[:cognito_user_pool_id], username: email)
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::UserNotFoundException
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.admin_reset_user_password(email:)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    client.admin_reset_user_password(user_pool_id: Rails.application.credentials.aws[:cognito_user_pool_id], username: email)
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.admin_respond_to_auth_challenge(email:, session:, new_password:)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    response = client.admin_respond_to_auth_challenge(
      user_pool_id: Rails.application.credentials.aws[:cognito_user_pool_id],
      client_id: Rails.application.credentials.aws[:cognito_client_id],
      challenge_name: "NEW_PASSWORD_REQUIRED",
      session: session,
      challenge_responses: { "USERNAME" => email, "NEW_PASSWORD" => new_password, "SECRET_HASH" => calculate_secret_hash(email) }
    )
    if response.authentication_result
      tokens = response.authentication_result
      { success: true, tokens: { id_token: tokens.id_token, access_token: tokens.access_token, refresh_token: tokens.refresh_token } }
    else
      { success: false, error: "Unable to complete password challenge", code: response.challenge_name || "ChallengeFailed" }
    end
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.forgot_password(email:)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    client.forgot_password(client_id: Rails.application.credentials.aws[:cognito_client_id], username: email, secret_hash: calculate_secret_hash(email))
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.confirm_forgot_password(email:, code:, new_password:)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    client.confirm_forgot_password(client_id: Rails.application.credentials.aws[:cognito_client_id], username: email,
      confirmation_code: code, password: new_password, secret_hash: calculate_secret_hash(email))
    { success: true }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.list_users(pagination_token: nil, filter: nil)
    client = Aws::CognitoIdentityProvider::Client.new(
      region: Rails.application.credentials.aws[:region],
      access_key_id: Rails.application.credentials.aws[:access_key_id],
      secret_access_key: Rails.application.credentials.aws[:secret_access_key]
    )
    params = { user_pool_id: Rails.application.credentials.aws[:cognito_user_pool_id] }
    params[:pagination_token] = pagination_token if pagination_token.present?
    params[:filter] = filter if filter.present?
    response = client.list_users(**params)
    users = response.users.map do |user|
      attributes = user.attributes.to_h { |attribute| [ attribute.name, attribute.value ] }
      { email: attributes["email"], username: user.username, status: user.user_status,
        email_verified: attributes["email_verified"] == "true", enabled: user.enabled, created_at: user.user_create_date }
    end
    { success: true, users: users, next_token: response.pagination_token }
  rescue Aws::CognitoIdentityProvider::Errors::ServiceError => e
    { success: false, error: e.message, code: e.code }
  end

  def self.list_all_users
    users = []
    token = nil
    loop do
      result = list_users(pagination_token: token)
      return result unless result[:success]
      users.concat(result[:users])
      token = result[:next_token]
      break if token.blank?
    end
    { success: true, users: users }
  end

  # Verify JWT token from frontend
  def self.verify_token(token)
    jwks_url = "https://cognito-idp.#{Rails.application.credentials.aws[:region]}.amazonaws.com/#{Rails.application.credentials.aws[:cognito_user_pool_id]}/.well-known/jwks.json"
    jwks = HTTParty.get(jwks_url).parsed_response
    JWT.decode(token, nil, true, algorithms: [ "RS256" ], jwks: jwks)
  end

  private

  def self.handle_challenge(response, email)
    case response.challenge_name
    when "NEW_PASSWORD_REQUIRED"
      {
        success: false,
        challenge: "NEW_PASSWORD_REQUIRED",
        session: response.session,
        email: email
      }
    else
      { error: "Unhandled challenge: #{response.challenge_name}", code: response.challenge_name }
    end
  end
end
