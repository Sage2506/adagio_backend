require "test_helper"

class Api::V1::AuthControllerTest < ActionDispatch::IntegrationTest
  test "login returns password challenge without cookies" do
    CognitoAuth.stub :authenticate, { success: false, challenge: "NEW_PASSWORD_REQUIRED", session: "session", email: "new@example.com" } do
      post "/api/v1/auth/login", params: { email: "new@example.com", password: "temp" }, as: :json
      assert_response :ok
      assert_equal({ "challenge" => "NEW_PASSWORD_REQUIRED", "session" => "session" }, response.parsed_body)
      assert_nil cookies[:jwt]
    end
  end

  test "completes password challenge and sets cookies" do
    result = { success: true, tokens: { id_token: "id-token", access_token: "access-token", refresh_token: "refresh-token" } }
    CognitoAuth.stub :admin_respond_to_auth_challenge, result do
      post "/api/v1/auth/complete_new_password", params: { email: "new@example.com", session: "session", new_password: "Password1" }, as: :json
      assert_response :ok
      assert_equal({ "success" => true }, response.parsed_body)
      assert_equal "id-token", cookies[:jwt]
      assert_equal "refresh-token", cookies[:refresh_token]
    end
  end

  test "expired password challenge returns unauthorized" do
    CognitoAuth.stub :admin_respond_to_auth_challenge, { success: false, code: "NotAuthorizedException", error: "Invalid session" } do
      post "/api/v1/auth/complete_new_password", params: { email: "new@example.com", session: "expired", new_password: "Password1" }, as: :json
      assert_response :unauthorized
      assert_equal "challenge_expired", response.parsed_body["error"]
    end
  end

  test "password policy errors do not expire the challenge" do
    CognitoAuth.stub :admin_respond_to_auth_challenge, { success: false, code: "InvalidPasswordException", error: "Password rejected" } do
      post "/api/v1/auth/complete_new_password", params: { email: "new@example.com", session: "session", new_password: "bad" }, as: :json
      assert_response :unprocessable_entity
      assert_equal "Password rejected", response.parsed_body["error"]
    end
  end

  test "forgot password does not reveal unknown email" do
    CognitoAuth.stub :forgot_password, { success: false, error: "unknown", code: "UserNotFoundException" } do
      post "/api/v1/auth/forgot_password", params: { email: "unknown@example.com" }, as: :json
      assert_response :ok
      assert_equal({ "success" => true }, response.parsed_body)
    end
  end

  test "forgot password accepts missing email without calling Cognito" do
    CognitoAuth.stub :forgot_password, ->(**) { flunk "Cognito should not be called" } do
      post "/api/v1/auth/forgot_password", params: {}, as: :json
      assert_response :ok
      assert_equal({ "success" => true }, response.parsed_body)
    end
  end

  test "confirm forgot password reports invalid and expired codes" do
    %w[CodeMismatchException ExpiredCodeException].each do |code|
      CognitoAuth.stub :confirm_forgot_password, { success: false, code: code, error: "bad code" } do
        post "/api/v1/auth/confirm_forgot_password", params: { email: "new@example.com", code: "123456", new_password: "Password1" }, as: :json
        assert_response :unprocessable_entity
        assert_equal "invalid_code", response.parsed_body["error"]
      end
    end
  end

  test "me returns all active permissions with grants" do
    get "/api/v1/auth/me"
    assert_response :success
    body = response.parsed_body
    assert_equal "test@example.com", body.fetch("email")
    assert_equal "admin", body.fetch("role")
    assert_includes body.fetch("permissions"), { "key" => "manage_other_users_permissions", "category" => "users", "granted" => true }
    assert_includes body.fetch("permissions"), { "key" => "create_order", "category" => "orders", "granted" => false }
    assert_not_includes body.fetch("permissions").pluck("key"), "inactive_action"
  end

  test "rejects a token with no matching user" do
    CognitoAuth.stub :verify_token, [ { "email" => "missing@example.com" } ] do
      get "/api/v1/auth/me"
      assert_response :unauthorized
    end
  end

  test "returns immediately for an invalid token" do
    CognitoAuth.stub :verify_token, ->(_) { raise JWT::DecodeError, "invalid" } do
      get "/api/v1/auth/me"
      assert_response :unauthorized
    end
  end
end
