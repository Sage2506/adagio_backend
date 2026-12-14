require "test_helper"

class Api::V1::UsersControllerTest < ActionDispatch::IntegrationTest
  def as_user(user, &block)
    CognitoAuth.stub :verify_token, [ { "email" => user.email } ], &block
  end

  def user_params(email: "new@example.com", role: "user")
    { name: "New", last_name: "User", email: email, phone_number: "", role: role, temporary_password: "Password1" }
  end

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

    test "create requires permission" do
      as_user(users(:regular)) do
        post "/api/v1/users", params: user_params, as: :json
        assert_response :forbidden
      end
    end

    test "create handles existing Cognito user" do
      as_user(users(:one)) do
        CognitoAuth.stub :admin_create_user, { success: false, error: "email_already_exists", code: "email_already_exists" } do
          post "/api/v1/users", params: user_params, as: :json
          assert_response :unprocessable_entity
          assert_equal "email_already_exists", response.parsed_body["code"]
        end
      end
    end

    test "create rolls back Cognito if Rails validation fails" do
      deleted = nil
      as_user(users(:one)) do
        CognitoAuth.stub :admin_create_user, { success: true } do
          CognitoAuth.stub :admin_delete_user, ->(email:) { deleted = email; { success: true } } do
            post "/api/v1/users", params: user_params(email: "bad-email"), as: :json
            assert_response :unprocessable_entity
            assert_equal "bad-email", deleted
          end
        end
      end
    end

    test "create returns user with no permissions or password digest" do
      as_user(users(:one)) do
        CognitoAuth.stub :admin_create_user, { success: true } do
          post "/api/v1/users", params: user_params, as: :json
          assert_response :created
          assert_not response.parsed_body.key?("password_digest")
          assert_empty User.find_by!(email: "new@example.com").user_permissions
        end
      end
    end

    test "rejects super admin role for create and reconcile" do
      as_user(users(:one)) do
        post "/api/v1/users", params: user_params(role: "super_admin"), as: :json
        assert_response :unprocessable_entity
        post "/api/v1/users/reconcile", params: user_params(role: "super_admin"), as: :json
        assert_response :unprocessable_entity
      end
    end

    test "reset password calls Cognito for user" do
      called = nil
      as_user(users(:one)) do
        CognitoAuth.stub :admin_reset_user_password, ->(email:) { called = email; { success: true } } do
          post "/api/v1/users/#{users(:regular).id}/reset_password"
          assert_response :ok
          assert_equal users(:regular).email, called
          assert_equal({ "success" => true }, response.parsed_body)
        end
      end
    end

    test "reconcile handles missing and duplicate users and succeeds" do
      as_user(users(:one)) do
        post "/api/v1/users/reconcile", params: user_params(email: users(:regular).email), as: :json
        assert_response :conflict
        CognitoAuth.stub :list_users, { success: true, users: [] } do
          post "/api/v1/users/reconcile", params: user_params, as: :json
          assert_response :not_found
        end
        CognitoAuth.stub :list_users, { success: true, users: [ { email: "new@example.com" } ] } do
          post "/api/v1/users/reconcile", params: user_params, as: :json
          assert_response :created
          assert_equal "new@example.com", response.parsed_body["email"]
          assert_empty User.find_by!(email: "new@example.com").user_permissions
        end
      end
    end

    test "lists orphans excluding matching emails" do
      entries = [ { email: users(:one).email.upcase, username: "existing" }, { email: "orphan@example.com", username: "orphan" } ]
      as_user(users(:one)) do
        CognitoAuth.stub :list_all_users, { success: true, users: entries } do
          get "/api/v1/users/cognito_orphans"
          assert_response :ok
          assert_equal [ "orphan" ], response.parsed_body.pluck("username")
        end
      end
    end

    test "paginated users includes required fields and preserves index" do
      as_user(users(:one)) do
        get "/api/v1/users/paginated"
        assert_response :ok
        assert response.parsed_body["data"].first.key?("phone_number")
        assert response.parsed_body.key?("pages")
        get "/api/v1/users"
        assert_response :ok
        assert_kind_of Array, response.parsed_body
      end
    end

      test "paginates users across separate pages" do
        User.insert_all!(12.times.map do |index|
          { name: "Page", last_name: "User", email: "page#{index}@example.com", password_digest: "digest" }
        end)
        as_user(users(:one)) do
          get "/api/v1/users/paginated"
          assert_response :ok
          first = response.parsed_body
          assert_equal 10, first.fetch("data").length
          assert_equal User.count, first.fetch("total")
          assert first.fetch("links").fetch("next").present?
          get "/api/v1/users/paginated", params: { page: { page: 2 } }
          assert_response :ok
          second = response.parsed_body.fetch("data")
          assert_empty first.fetch("data").pluck("id") & second.pluck("id")
          assert_equal User.count, first.fetch("data").length + second.length
        end
      end
end
