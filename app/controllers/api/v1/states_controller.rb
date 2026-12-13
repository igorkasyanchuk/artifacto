module Api
  module V1
    # Reader state for one artifact (see Artifact#write_state!). The wrapper page
    # relays what the artifact's window.artifacto saves; an agent reads it before
    # rewriting the page, and reshapes it with the edit token. Anonymous to write,
    # like comments: whoever holds the link is whoever ticks the boxes.
    class StatesController < ApplicationController
      include ArtifactApi

      # Refused before anything reads it: load_artifact touches params, which
      # parses the whole JSON body, and this one is anonymous at 120 a minute.
      # Four times the cap leaves room for a client that \u-escapes every
      # non-ASCII character; the cap itself is checked on what would be stored.
      MAX_BODY_BYTES = 4 * Artifact::MAX_STATE_BYTES
      prepend_before_action only: :update do
        if request.content_length.to_i > MAX_BODY_BYTES
          render json: { error: "state would exceed #{Artifact::MAX_STATE_BYTES} bytes" }, status: 413
        end
      end

      before_action :require_pin
      # PATCH merges and is anyone's; PUT replaces the lot and is the owner's.
      before_action :require_edit_token, if: -> { request.put? }

      # The frame batches what it saves, so this is a ceiling on a reader clicking
      # through a long checklist, not on a script — that is what the size cap is for.
      rate_limit to: 120, within: 1.minute, only: :update, with: -> { too_many_requests }

      rescue_from Artifact::InvalidState do |error|
        render json: { error: error.message }, status: :unprocessable_entity
      end

      def show = render(json: { state: @artifact.state })

      def update
        render json: { state: @artifact.write_state!(submitted_state, replace: request.put?) }
      end

      private
        # A state write never needs the body, and one row can carry megabytes of it.
        def artifact_scope = Artifact.without_content

        # The raw JSON rather than params: a value is whatever JSON can say, and
        # params would mangle it (an empty array, a form post's strings). It also
        # leaves a cross-site form post with nothing this action will parse.
        def submitted_state
          body = JSON.parse(request.raw_post)
          body["state"] if body.is_a?(Hash)
        rescue JSON::ParserError
          raise Artifact::InvalidState, %(send JSON: {"state": {...}})
        end
    end
  end
end
