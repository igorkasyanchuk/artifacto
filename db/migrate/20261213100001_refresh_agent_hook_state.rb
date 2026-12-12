# artifact_agent.js now carries the state SDK (window.artifacto) and is spliced
# in at the top of the document instead of before </body>, so an artifact's own
# scripts find it already defined. Existing rows are re-spliced — see the note on
# AgentInjector. Batched small for the same reason as RefreshAgentHookAnchorPoint.
class RefreshAgentHookState < ActiveRecord::Migration[8.1]
  def up
    Artifact.find_each(batch_size: 50, &:refresh_agent_hook!)
  end

  def down = nil
end
