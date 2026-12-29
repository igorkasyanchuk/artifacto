class ApplicationController < ActionController::Base
  allow_browser versions: :modern

  private
    # Devise's hook. Without a page to go back to, land where the account is of use.
    def after_sign_in_path_for(user)
      stored_location_for(user) || (user.admin? ? admin_root_path : account_path)
    end

    def client_ip_hash = Artifact.hash_ip(request.remote_ip)

    def content_url_for(artifact, token: nil) = artifact.content_url(base: request.base_url, token: token)

    def pin_verifier = Rails.application.message_verifier(:artifact_pin)
end
