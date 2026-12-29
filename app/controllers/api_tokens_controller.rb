class ApiTokensController < ApplicationController
  before_action :authenticate_user!

  # The plaintext crosses the redirect in the flash, which lives in the encrypted
  # session cookie and is gone after the next page. Nothing else ever holds it.
  def create
    token = current_user.api_tokens.new(name: params[:name].to_s.strip)

    if token.save
      redirect_to account_path, flash: { api_token: token.plaintext }
    else
      redirect_to account_path, alert: token.errors.full_messages.to_sentence
    end
  end

  def destroy
    token = current_user.api_tokens.find(params[:id])
    token.destroy!
    redirect_to account_path, notice: "Revoked #{token.name}."
  end
end
