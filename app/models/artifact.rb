require "zlib"
require "stringio"

class Artifact < ApplicationRecord
  # Raised for anything wrong with the uploaded body. Carries the HTTP status the
  # API should answer with, so controllers stay a single rescue.
  class InvalidSource < StandardError
    attr_reader :status

    def initialize(message, status)
      super(message)
      @status = status
    end
  end

  # Raised for a state write the API should refuse with 422.
  class InvalidState < StandardError; end

  FORMATS = %w[html markdown].freeze
  SLUG_LENGTH = 22
  TTL_DAYS = (1..30)

  belongs_to :user, optional: true
  has_many :abuse_reports, dependent: :delete_all
  has_many :comments, dependent: :delete_all

  encrypts :creator_ip

  IP_RETENTION = 30.days

  # Gives us #pin=, #pin_digest and #authenticate_pin without hand-rolling bcrypt.
  has_secure_password :pin, validations: false
  PIN_MIN_LENGTH = 6

  # Only checked when a PIN is being set; the plaintext is not kept after that.
  validates :pin, length: { minimum: PIN_MIN_LENGTH }, allow_nil: true
  # bcrypt reads 72 bytes, not characters; past that, the rest of the PIN is ignored.
  validate { errors.add(:pin, :too_long, count: 72) if pin.to_s.bytesize > 72 }

  validates :slug, presence: true, uniqueness: true, format: { with: /\A[a-z0-9]{#{SLUG_LENGTH}}\z/ }
  validates :format, inclusion: { in: FORMATS }
  validates :content, :edit_token_digest, :expires_at, presence: true

  scope :live, -> { where(blocked_at: nil).where(expires_at: Time.current..) }

  # Every column but the body. The wrapper page, the comments API and a 304 never
  # read it, and one row can carry megabytes of it. Such a record cannot be saved:
  # validation reads content.
  scope :without_content, -> { select(column_names - [ "content" ]) }

  def self.max_bytes = ENV.fetch("MAX_UPLOAD_BYTES", 5.megabytes).to_i

  # An admin can raise or lower the ceiling for one account; everyone else, signed
  # in or not, gets TTL_DAYS. The default never exceeds it.
  def self.max_ttl_days(user = nil) = user&.max_ttl_days || TTL_DAYS.max
  def self.default_ttl_days(user = nil) = [ ENV.fetch("DEFAULT_TTL_DAYS", 14).to_i, max_ttl_days(user) ].min

  # How long a served artifact stays fresh in browsers and at the edge. A PUT keeps
  # the URL, so every second here is a second a reader can still be looking at the
  # previous version — lower it on an instance where updates need to land fast, at
  # the cost of an origin hit per view. Zero disables caching entirely.
  def self.cache_seconds = ENV.fetch("ARTIFACT_CACHE_SECONDS", 300).to_i

  # Lowercase only: the slug is part of a hostname and browsers normalise those to
  # lowercase, so a mixed-case slug would never resolve. 22 chars of [a-z0-9] is
  # still ~113 bits — this is what stands in for a login.
  SLUG_ALPHABET = [ *"a".."z", *"0".."9" ].freeze

  def self.generate_slug = SecureRandom.alphanumeric(SLUG_LENGTH, chars: SLUG_ALPHABET)
  def self.generate_edit_token = SecureRandom.alphanumeric(32)
  def self.digest_token(token) = Digest::SHA256.hexdigest(token.to_s)

  # Every base64 image in the body, hashed. Used both to reject known-bad uploads
  # and to seed the blocklist when an artifact is taken down.
  DATA_IMAGE = %r{data:image/[a-z.+-]+;base64,([A-Za-z0-9+/=]+)}i

  def self.embedded_image_digests(html)
    html.to_s.scan(DATA_IMAGE).flatten.map { |payload| Digest::SHA256.hexdigest(payload) }.uniq
  end

  def self.hash_ip(ip)
    OpenSSL::HMAC.hexdigest("SHA256", ENV.fetch("IP_HASH_SECRET", "dev-secret"), ip.to_s)
  end

  # The plaintext edit token, available only on the instance that just created it.
  attr_reader :edit_token

  def self.create_from_source!(source, format: "html", ttl_days: nil, **attrs)
    artifact = new(attrs)
    artifact.slug = generate_slug
    artifact.assign_edit_token
    artifact.ttl_days = ttl_days
    artifact.assign_source(source, format: format)
    artifact.save!
    artifact
  end

  def assign_edit_token
    @edit_token = self.class.generate_edit_token
    self.edit_token_digest = self.class.digest_token(@edit_token)
  end

  def authenticate_edit_token(token)
    return false if token.blank?

    ActiveSupport::SecurityUtils.secure_compare(edit_token_digest, self.class.digest_token(token))
  end

  # Reads user, so on a new record that has to be assigned first.
  def ttl_days=(days)
    days = (days.presence || self.class.default_ttl_days(user)).to_i
    max = self.class.max_ttl_days(user)
    unless days.between?(TTL_DAYS.min, max)
      raise InvalidSource.new("expires_in_days must be between #{TTL_DAYS.min} and #{max}", :unprocessable_entity)
    end

    self.expires_at = days.days.from_now
  end

  def ttl_days = ((expires_at - Time.current) / 1.day).ceil

  # Validates, renders and compresses in one shot. The agent hook is injected here
  # rather than on every request, so serving is a straight byte dump.
  def assign_source(source, format: "html")
    format = format.presence || "html"
    raise InvalidSource.new("unknown format", :unprocessable_entity) unless FORMATS.include?(format)

    source = source.to_s.dup.force_encoding(Encoding::UTF_8)
    raise InvalidSource.new("file is empty", :unprocessable_entity) if source.empty?
    raise InvalidSource.new("file is not valid UTF-8", :unprocessable_entity) unless source.valid_encoding?
    raise InvalidSource.new("file exceeds #{self.class.max_bytes} bytes", 413) if source.bytesize > self.class.max_bytes

    digests = [ Digest::SHA256.hexdigest(source) ] + self.class.embedded_image_digests(source)
    raise InvalidSource.new("content is blocked", 451) if BlockedHash.blocks?(digests)

    self.format = format
    self.byte_size = source.bytesize
    self.sha256 = digests.first
    self.content = self.class.gzip(AgentInjector.inject(render(source)))
  end

  # Uncompressed body exactly as browsers receive it (agent hook included).
  def served_html = self.class.gunzip(content)

  # What was uploaded, recovered from what we serve. Used by the integrity test.
  def source_html = AgentInjector.strip(served_html)

  # Re-splices the current hook into an already-stored body. The uploaded source
  # is untouched, so sha256 stays right; only the injected block changes.
  #
  # Bumping AgentInjector::VERSION without running this over existing rows leaves
  # them serving the hook they were written with — which the wrapper's comment
  # overlay cannot talk to, and which a markdown artifact's CSP hash no longer
  # covers, so the browser blocks it outright. See the backfill migration.
  def refresh_agent_hook!
    refreshed = AgentInjector.inject(source_html)
    return false if refreshed == served_html

    update_columns(content: self.class.gzip(refreshed), updated_at: Time.current)
    true
  end

  # Reader state: what the page saved through window.artifacto — a ticked box, a
  # picked option, a typed note — keyed by names the artifact chose. It lives
  # beside the body, not in it, so a PUT that replaces the body keeps it. Shared
  # by everyone holding the link, like comments.
  MAX_STATE_BYTES = 64.kilobytes
  MAX_STATE_KEY = 200

  # Merges changes into the stored state, a nil value removing its key, or with
  # replace: true swaps the whole thing. Under a row lock, so two readers ticking
  # different boxes at the same moment both land. Returns the state as stored.
  #
  # ponytail: the merge is per key, so within one key the last write wins — two
  # readers ticking different members of one checkbox set (an array) at the same
  # moment keep only the later tick. One key per item avoids it, and the skill
  # says so; add server-side array add/remove if shared sets ever matter.
  #
  # update_all, not save: saving validates content, which this record may not
  # have loaded, and a state write must not move updated_at — that is the ETag
  # of the body, which did not change.
  def write_state!(changes, replace: false)
    raise InvalidState, "state must be a JSON object" unless changes.is_a?(Hash)
    if changes.keys.any? { |key| key.empty? || key.length > MAX_STATE_KEY }
      raise InvalidState, "state keys must be 1 to #{MAX_STATE_KEY} characters"
    end
    # Postgres cannot store \u0000 in jsonb and would answer with a 500.
    raise InvalidState, "state cannot hold a NUL character" if nul?(changes)

    self.class.transaction do
      stored = replace ? {} : self.class.lock.where(id: id).pick(:state)
      merged = stored.merge(changes).compact
      if merged.to_json.bytesize > MAX_STATE_BYTES
        raise InvalidState, "state would exceed #{MAX_STATE_BYTES} bytes"
      end

      self.class.where(id: id).update_all(state: merged)
      merged
    end
  end

  def expired? = expires_at <= Time.current
  def blocked? = blocked_at.present?
  def pin? = pin_digest.present?

  # updated_at, not just the source hash: a Markdown body also depends on its
  # title and format, and a PUT changing only those must not answer 304.
  def etag = %("#{sha256[0, 16]}-#{updated_at.utc.strftime('%s%6N')}-#{AgentInjector::VERSION}")

  # `base` is the requesting origin, used only in single-origin mode. Nil there
  # yields a root-relative URL, which is what the wrapper's iframe wants anyway.
  def content_url(base: nil, token: nil)
    config = Rails.configuration.x

    url =
      if config.content_host
        host = "#{slug}.#{config.content_host}"
        host = "#{host}:#{config.content_port}" if config.content_port
        "#{config.content_scheme}://#{host}/"
      else
        "#{base}/raw/#{slug}"
      end

    token ? "#{url}?t=#{CGI.escape(token)}" : url
  end

  def self.gzip(string)
    io = StringIO.new(+"", "wb")
    writer = Zlib::GzipWriter.new(io, Zlib::BEST_COMPRESSION)
    writer.write(string)
    writer.close
    io.string
  end

  def self.gunzip(bytes)
    Zlib::GzipReader.new(StringIO.new(bytes.to_s.b)).read.force_encoding(Encoding::UTF_8)
  end

  private
    def nul?(value)
      case value
      when String then value.include?("\0")
      when Hash then value.any? { |key, item| nul?(key) || nul?(item) }
      when Array then value.any? { |item| nul?(item) }
      else false
      end
    end

    # HTML is served untouched — sanitizing it would break every interactive
    # artifact. Isolation (separate origin + CSP) is the boundary, not scrubbing.
    # Markdown is ours, so we render and sanitize it and it never runs foreign JS.
    def render(source)
      return source if format == "html"

      MarkdownDocument.render(source, title: title)
    end
end
