class User < ApplicationRecord
  require "securerandom"
  has_many :lessons
  has_many :orders
  has_many :payments
  has_many :user_disciplines
  has_many :disciplines, through: :user_disciplines
  has_many :user_permissions
  has_many :permissions, through: :user_permissions

  has_secure_password

  validates :email, presence: true, uniqueness: true,
    format: { with: URI::MailTo::EMAIL_REGEXP }

  validates :password, presence: true

  # Roles only determine whose permissions a user may manage.
  enum :role, { user: 0, admin: 1, super_admin: 2 }

  def permission_keys
    permissions.where(is_active: true, user_permissions: { granted: true }).pluck(:key)
  end
end
