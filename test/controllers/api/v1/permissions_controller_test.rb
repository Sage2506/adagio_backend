require "test_helper"

class Api::V1::PermissionsControllerTest < ActionDispatch::IntegrationTest
  def as_user(user, &block)
    CognitoAuth.stub :verify_token, [ { "email" => user.email } ], &block
  end

  test "requires authentication" do
    CognitoAuth.stub :verify_token, ->(_) { raise JWT::DecodeError, "invalid" } do
      get "/api/v1/permissions"
      assert_response :unauthorized
    end
  end

  test "requires both super admin role and create permission" do
    as_user(users(:one)) do
      post "/api/v1/permissions", params: { permission: { key: "new_action", name: "New", category: "orders" } }, as: :json
      assert_response :forbidden
    end
    user_permissions(:super_create).update!(granted: false)
    as_user(users(:super_admin)) do
      post "/api/v1/permissions", params: { permission: { key: "new_action", name: "New", category: "orders" } }, as: :json
      assert_response :forbidden
      assert_equal({ "error" => "forbidden", "permission" => "create_permission" }, response.parsed_body)
    end
  end

  test "validates the catalog and soft deletes permissions" do
    UserPermission.create!(user: users(:regular), permission: permissions(:order), granted: true)
    as_user(users(:super_admin)) do
      post "/api/v1/permissions", params: { permission: { key: "Bad-Key", name: "Bad", category: "unknown" } }, as: :json
      assert_response :unprocessable_entity
      post "/api/v1/permissions", params: { permission: { key: "new_action", name: "New", category: "orders" } }, as: :json
      assert_response :created
      delete "/api/v1/permissions/new_action"
      assert_response :no_content
      assert_not Permission.find_by!(key: "new_action").is_active
      get "/api/v1/permissions"
      assert_not_includes response.parsed_body.pluck("key"), "new_action"
      delete "/api/v1/permissions/create_order"
      assert_response :no_content
      assert_not_includes users(:regular).permission_keys, "create_order"
    end
  end
end
