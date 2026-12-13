# The wrapper page on the app host: branding, report button, TTL, and in phase 2
# the comment overlay. It never renders artifact HTML itself — that always comes
# from the content origin inside an iframe.
class ArtifactsController < ApplicationController
  # Its own layout: no Turbo, its own stylesheet, and nothing else this page does
  # not need. Everything here renders next to a frame full of somebody else's
  # JavaScript, so the surface on this origin stays as small as it can be.
  layout "artifact"

  UNLOCK_WINDOW = 10.minutes
  # The wrapper's own token, for the comments and state APIs. Long enough for a
  # reader working down a checklist all afternoon: each tick is a state write,
  # and with the 10-minute window every one after it would be refused and lost.
  # Never put in a URL the frame sees, so it does not widen what the frame has,
  # and minted for the API alone: the content zone and ?k= refuse it, or it would
  # be a 12-hour PIN bypass that every wrapper load renews.
  API_WINDOW = 12.hours

  before_action :load_artifact
  helper_method :fullscreen

  # A PIN is short by nature, so guesses are what has to be scarce: per reader,
  # and per artifact so a botnet spread across IPs still gets nowhere.
  rate_limit to: 10, within: 10.minutes, only: :unlock, name: "unlock-ip",
             with: -> { redirect_to artifact_path(params[:slug], fullscreen: fullscreen), alert: "Too many attempts, try again later." }
  rate_limit to: 20, within: 1.hour, only: :unlock, name: "unlock-slug", by: -> { params[:slug] },
             with: -> { redirect_to artifact_path(params[:slug], fullscreen: fullscreen), alert: "Too many attempts, try again later." }

  def show
    @unlock_token = valid_unlock_token
    @needs_pin = @artifact.pin? && @unlock_token.nil?
    @iframe_src = content_url_for(@artifact, token: @unlock_token) unless @needs_pin
    @api_token = pin_verifier.generate(@artifact.slug, expires_in: API_WINDOW, purpose: :api) if @unlock_token
  end

  def unlock
    if @artifact.pin? && @artifact.authenticate_pin(params[:pin].to_s)
      redirect_to artifact_path(@artifact.slug, k: pin_verifier.generate(@artifact.slug, expires_in: UNLOCK_WINDOW),
                                                fullscreen: fullscreen)
    else
      @needs_pin = true
      flash.now[:alert] = "Wrong PIN."
      render :show, status: :unauthorized
    end
  end

  private
    # 1 or nil: a condition in the view, and a value URL helpers leave out when nil.
    def fullscreen = (1 if ActiveModel::Type::Boolean.new.cast(params[:fullscreen]))

    def load_artifact
      @artifact = Artifact.without_content.find_by(slug: params[:slug])
      return render(:missing, status: :not_found) if @artifact.nil?
      return render(:blocked, status: :unavailable_for_legal_reasons) if @artifact.blocked?
      render(:expired, status: :gone) if @artifact.expired?
    end

    # Re-minted rather than passed through: the token the reader arrived with may
    # be seconds from expiring, and the comment overlay holds on to it for as
    # long as the page stays open. A reload therefore buys a fresh window.
    def valid_unlock_token
      return nil unless @artifact.pin?
      return nil unless pin_verifier.verified(params[:k].to_s) == @artifact.slug

      pin_verifier.generate(@artifact.slug, expires_in: UNLOCK_WINDOW)
    end
end
