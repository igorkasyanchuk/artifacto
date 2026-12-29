# Names the account behind an upload made with curl or by an agent. Optional: the
# API stays open without one. What a token buys is attribution and the account's own
# expiry limit; changing an artifact still takes that artifact's edit token.
class ApiToken < ApplicationRecord
  # Tells an account token from an edit token at a glance, and gives secret
  # scanners something to match on.
  PREFIX = "art_".freeze
  MAX_NAME = 60

  belongs_to :user

  validates :name, presence: true, length: { maximum: MAX_NAME }

  # Only on the instance that just created it; the database keeps the digest.
  attr_reader :plaintext

  before_create do
    @plaintext = "#{PREFIX}#{SecureRandom.alphanumeric(32)}"
    self.token_digest = Artifact.digest_token(@plaintext)
  end

  def self.authenticate(token)
    find_by(token_digest: Artifact.digest_token(token))&.tap { |found| found.update_columns(last_used_at: Time.current) }
  end
end
