module Authenticable
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_request!
  end

  private

  def authenticate_request!
    token = cookies[:jwt]
    begin
      decoded = CognitoAuth.verify_token(token)
      @current_user = User.find_by(email: decoded[0]["email"])
      return render json: { error: "User not found" }, status: :unauthorized unless @current_user

      @current_user_email = @current_user.email
    rescue JWT::DecodeError => e
      return render json: { error: "Invalid token: #{e.message}" }, status: :unauthorized # rubocop:disable Style/RedundantReturn
    end
  end
end
