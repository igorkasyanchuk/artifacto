# What a signed-in user can see about their own account: the expiry limit an admin
# gave it, and the API tokens that publish under its name.
class AccountsController < ApplicationController
  before_action :authenticate_user!
  before_action :no_store

  def show
    @tokens = current_user.api_tokens.order(created_at: :desc)
  end
end
