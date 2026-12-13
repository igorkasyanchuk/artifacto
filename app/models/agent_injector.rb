require "base64"

# Wraps the artifact-side hook (app/javascript/artifact_agent.js: the comment
# channel and the window.artifacto state SDK) and splices it into every stored
# artifact. Injecting at write time keeps serving a straight byte dump; the cost
# is that a stored row keeps whatever script was current when it was written.
#
# So: changing artifact_agent.js means bumping VERSION *and* backfilling existing
# rows with Artifact#refresh_agent_hook!, the way db/migrate/*_refresh_agent_hook
# does. Skip the backfill and old artifacts keep a hook the wrapper cannot talk
# to — and a Markdown artifact is served a csp_hash that does not match its own
# inline script, which blocks the script entirely.
module AgentInjector
  VERSION = 11
  OPEN_MARKER = "<!--artifacto:agent-->"
  CLOSE_MARKER = "<!--/artifacto:agent-->"
  # No trailing \n?: the block is spliced in after <head>, where the upload's own
  # newline usually follows, and stripping that would change the source.
  BLOCK = /#{Regexp.escape(OPEN_MARKER)}.*?#{Regexp.escape(CLOSE_MARKER)}/m

  # Where the hook goes, best first. At the top rather than before </body>: it
  # defines window.artifacto, and the artifact's own scripts have to find it
  # already there. Never ahead of the doctype, which would drop the page into
  # quirks mode. ponytail: a regex, not a parser — a "<head>" inside an earlier
  # comment would win; parse with Nokogiri if that ever shows up. A quoted
  # attribute is skipped whole: `<html x-data="{ wide: w > 600 }">` ends at its
  # last ">", and splicing at the first would land the hook inside the value.
  OPENINGS = %w[head html !doctype].map { |name| /<#{name}\b(?:"[^"]*"|'[^']*'|[^"'>])*>/i }.freeze

  class << self
    def script
      @script ||= Rails.root.join("app/javascript/artifact_agent.js").read
        .sub("__PARENT_ORIGIN__", Rails.configuration.x.app_origin || "*")
    end

    # CSP source expression, so Markdown artifacts can run this script and
    # nothing else. A hash, not a nonce: a nonce would have to be unique per
    # response and that makes the artifact uncacheable on the CDN.
    def csp_hash
      @csp_hash ||= "'sha256-#{Base64.strict_encode64(Digest::SHA256.digest(script))}'"
    end

    def block
      @block ||= "#{OPEN_MARKER}<script>#{script}</script>#{CLOSE_MARKER}"
    end

    def inject(html)
      return html if html.include?(OPEN_MARKER)

      # Only the prologue: a "<head>" in a script string further down is text, and
      # splicing the hook into it would end that script early.
      prologue = html[0, html.index(/<(?:body|script|style)\b/i) || html.length]
      index = OPENINGS.lazy.filter_map { |opening| prologue.match(opening)&.end(0) }.first || 0
      html.dup.insert(index, block)
    end

    def strip(html) = html.gsub(BLOCK, "")
  end
end
