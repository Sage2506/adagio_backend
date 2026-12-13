class Permission < ApplicationRecord
  CATEGORIES = %w[orders users academics finance].freeze

  has_many :user_permissions
  has_many :users, through: :user_permissions

  validates :key, presence: true, uniqueness: true, format: { with: /\A[a-z][a-z0-9_]*\z/ }
  validates :name, presence: true
  validates :category, inclusion: { in: CATEGORIES }

  before_destroy { throw :abort }
end
