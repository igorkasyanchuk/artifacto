module Admin
  class UsersController < BaseController
    def index
      @users = User.left_joins(:artifacts)
                   .select("users.*, COUNT(artifacts.id) AS artifacts_count")
                   .group("users.id")
                   .order(created_at: :desc)
    end

    # Always a plain user: promoting is a second, deliberate click.
    def create
      user = User.new(params.expect(user: %i[email password max_ttl_days]))

      if user.save
        redirect_to admin_users_path, notice: "Created #{user.email}."
      else
        redirect_to admin_users_path, alert: user.errors.full_messages.to_sentence
      end
    end

    # The two things an admin decides about somebody else's account: the role, and
    # how long its artifacts may live. Each has its own form, so either may be absent.
    def update
      user = User.find(params[:id])
      changes = params.require(:user)

      if user == current_user && changes.key?(:role)
        return redirect_to admin_users_path, alert: "You cannot change your own role."
      end

      user.role = changes[:role] if changes.key?(:role)
      user.max_ttl_days = changes[:max_ttl_days] if changes.key?(:max_ttl_days)

      if user.save
        redirect_to admin_users_path, notice: "Saved #{user.email}: #{user.role}, up to #{Artifact.max_ttl_days(user)} days."
      else
        redirect_to admin_users_path, alert: user.errors.full_messages.to_sentence
      end
    end
  end
end
