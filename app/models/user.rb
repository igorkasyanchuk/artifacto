class User < ApplicationRecord
  ROLES = %w[user admin].freeze

  # The longest lifetime an admin can hand one account. Ten years: a guard against a
  # typo, not a policy.
  MAX_TTL_DAYS = 3_650

  # No :registerable or :recoverable — publishing needs no account, so public
  # signup and password reset would be unauthenticated, unrate-limited endpoints
  # buying nothing. db:seed makes the first admin, /admin/users the rest.
  devise :database_authenticatable, :rememberable, :validatable

  has_many :artifacts, dependent: :nullify
  has_many :api_tokens, dependent: :delete_all

  validates :role, inclusion: { in: ROLES }
  validates :max_ttl_days, numericality: { only_integer: true, in: 1..MAX_TTL_DAYS }, allow_nil: true

  scope :admins, -> { where(role: "admin") }

  def admin? = role == "admin"
end
