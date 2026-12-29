module Admin
  class ArtifactsController < BaseController
    def index
      # Without the bodies: neither view reads them, and fifty rows of them is a lot
      # of memory to spend on a list.
      artifacts = Artifact.without_content.includes(:user).order(created_at: :desc)
      @reported = artifacts.where(id: AbuseReport.pending.select(:artifact_id))
      @recent = artifacts.limit(50)
      @view = params[:view] == "table" ? "table" : "cards"
    end

    def block
      artifact = Artifact.find_by!(slug: params[:slug])
      artifact.update!(blocked_at: Time.current)
      BlockedHash.record_artifact!(artifact, reason: "admin-block")
      artifact.abuse_reports.pending.update_all(handled_at: Time.current)
      PurgeCdnCacheJob.perform_later(artifact.slug)
      redirect_back_or_to admin_artifacts_path, notice: "Blocked #{artifact.slug}."
    end

    def destroy
      artifact = Artifact.find_by!(slug: params[:slug])
      artifact.destroy!
      PurgeCdnCacheJob.perform_later(artifact.slug)
      redirect_back_or_to admin_artifacts_path, notice: "Deleted #{artifact.slug}."
    end
  end
end
