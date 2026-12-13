module Authorizable
  extend ActiveSupport::Concern

  class_methods do
    def authorize_permission!(key, **options)
      before_action(-> { authorize_permission!(key) }, **options)
    end
  end

  private

  def authorize_permission!(key)
    return if @current_user.permission_keys.include?(key)

    render json: { error: "forbidden", permission: key }, status: :forbidden
  end
end
