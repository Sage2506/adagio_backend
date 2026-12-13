require "test_helper"

class Api::V1::UsersPermissionsControllerTest < ActionDispatch::IntegrationTest
  def as_user(user, &block)
    CognitoAuth.stub :verify_token, [ { "email" => user.email } ], &block
  end

  def update_user(user, entries = [ { key: "create_order", granted: true } ])
    put "/api/v1/users/#{user.id}/permissions", params: { permissions: entries }, as: :json
  end

  test "requires authentication" do
    CognitoAuth.stub :verify_token, ->(_) { raise JWT::DecodeError, "invalid" } do
      get "/api/v1/permissions/users"
      assert_response :unauthorized
    end
  end

  test "admin with permission edits a user" do
    update_user(users(:regular))
    assert_response :success
    assert_includes users(:regular).permission_keys, "create_order"
  end

  test "admin cannot edit another admin or themselves" do
    update_user(users(:two))
    assert_response :forbidden
    update_user(users(:one))
    assert_response :forbidden
  end

  test "super admin can edit an admin" do
    as_user(users(:super_admin)) do
      update_user(users(:two))
      assert_response :success
      assert_includes users(:two).permission_keys, "create_order"
    end
  end

  test "manager without a grant cannot edit" do
    user_permissions(:admin_manage).update!(granted: false)
    update_user(users(:regular))
    assert_response :forbidden
    assert_equal "manage_other_users_permissions", response.parsed_body.fetch("permission")
  end

  test "all users can view their own but not another user's permissions" do
    as_user(users(:regular)) do
      get "/api/v1/users/#{users(:regular).id}/permissions"
      assert_response :success
      get "/api/v1/users/#{users(:one).id}/permissions"
      assert_response :forbidden
    end
  end

  test "invalid or inactive keys cannot partially update grants" do
    update_user(users(:regular), [ { key: "create_order", granted: true }, { key: "inactive_action", granted: true } ])
    assert_response :unprocessable_entity
    assert_not_includes users(:regular).permission_keys, "create_order"
  end

  test "listing uses paginated response" do
    get "/api/v1/permissions/users"
    assert_response :success
    assert_equal User.count, response.parsed_body.fetch("total")
    assert response.parsed_body.key?("links")
    assert response.parsed_body.key?("pages")
  end
end
