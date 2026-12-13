require "test_helper"

class Api::V1::AuthControllerTest < ActionDispatch::IntegrationTest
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
