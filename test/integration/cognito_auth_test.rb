require "test_helper"

class CognitoAuthTest < ActiveSupport::TestCase
  def with_client
    credentials = { region: "us-east-1", access_key_id: "key", secret_access_key: "secret",
      cognito_client_id: "client", cognito_client_secret: "client-secret", cognito_user_pool_id: "pool" }
    client = Aws::CognitoIdentityProvider::Client.new(stub_responses: true, region: "us-east-1")
    Rails.application.credentials.stub :aws, credentials do
      Aws::CognitoIdentityProvider::Client.stub :new, client do
        yield client
      end
    end
  end

  test "authenticate exposes the password challenge" do
    with_client do |client|
      client.stub_responses(:initiate_auth, { challenge_name: "NEW_PASSWORD_REQUIRED", session: "session" })
      assert_equal({ success: false, challenge: "NEW_PASSWORD_REQUIRED", session: "session", email: "new@example.com" },
        CognitoAuth.authenticate("new@example.com", "Temporary1"))
    end
  end

  test "creates Cognito user with email delivery and maps duplicates" do
    with_client do |client|
      assert CognitoAuth.admin_create_user(email: "new@example.com", temporary_password: "Temporary1", name: "New")[:success]
      request = client.api_requests.last[:params]
      assert_equal [ "EMAIL" ], request[:desired_delivery_mediums]
      assert_equal "Temporary1", request[:temporary_password]
      assert_nil request[:message_action]
      client.stub_responses(:admin_create_user, "UsernameExistsException")
      assert_equal "email_already_exists", CognitoAuth.admin_create_user(email: "new@example.com", temporary_password: "Temporary1")[:code]
    end
  end

  test "challenge response includes client secret hash and returns tokens" do
    with_client do |client|
      client.stub_responses(:admin_respond_to_auth_challenge, { authentication_result: { id_token: "id", access_token: "access", refresh_token: "refresh" } })
      result = CognitoAuth.admin_respond_to_auth_challenge(email: "new@example.com", session: "session", new_password: "Password1")
      assert_equal "id", result[:tokens][:id_token]
      params = client.api_requests.last[:params]
      assert_equal "NEW_PASSWORD_REQUIRED", params[:challenge_name]
      assert_equal CognitoAuth.calculate_secret_hash("new@example.com"), params[:challenge_responses]["SECRET_HASH"]
    end
  end

  test "password recovery calls Cognito and preserves error codes" do
    with_client do |client|
      assert CognitoAuth.admin_reset_user_password(email: "new@example.com")[:success]
      assert_equal :admin_reset_user_password, client.api_requests.last[:operation_name]
      assert CognitoAuth.forgot_password(email: "new@example.com")[:success]
      assert_equal CognitoAuth.calculate_secret_hash("new@example.com"), client.api_requests.last[:params][:secret_hash]
      client.stub_responses(:confirm_forgot_password, "CodeMismatchException")
      result = CognitoAuth.confirm_forgot_password(email: "new@example.com", code: "123456", new_password: "Password1")
      assert_not result[:success]
      assert_equal "CodeMismatchException", result[:code]
    end
  end

  test "expired challenge preserves Cognito error" do
    with_client do |client|
      client.stub_responses(:admin_respond_to_auth_challenge, "NotAuthorizedException")
      result = CognitoAuth.admin_respond_to_auth_challenge(email: "new@example.com", session: "session", new_password: "Password1")
      assert_not result[:success]
      assert_equal "NotAuthorizedException", result[:code]
    end
  end

  test "lists every Cognito page" do
    with_client do |client|
      client.stub_responses(:list_users,
        { users: [ { username: "one", attributes: [ { name: "email", value: "one@example.com" } ] } ], pagination_token: "next" },
        { users: [ { username: "two", attributes: [ { name: "email", value: "two@example.com" } ] } ] })
      result = CognitoAuth.list_all_users
      assert result[:success]
      assert_equal %w[one@example.com two@example.com], result[:users].pluck(:email)
      assert_equal "next", client.api_requests.last[:params][:pagination_token]
    end
  end
end
