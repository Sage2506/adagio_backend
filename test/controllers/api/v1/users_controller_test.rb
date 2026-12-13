require "test_helper"

class Api::V1::UsersControllerTest < ActionDispatch::IntegrationTest
  test "user mutations require authentication" do
    CognitoAuth.stub :verify_token, ->(_) { raise JWT::DecodeError, "invalid" } do
      post api_v1_users_url, params: { user: { email: "new@example.com" } }, as: :json
      assert_response :unauthorized
      put api_v1_user_url(users(:regular)), params: { user: { name: "Changed" } }, as: :json
      assert_response :unauthorized
      delete api_v1_user_url(users(:regular)), as: :json
      assert_response :unauthorized
    end
  end
end
