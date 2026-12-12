# What readers do on an artifact — a ticked box, a picked option, a typed note —
# kept beside it rather than in the body, so a PUT that replaces the body keeps it.
class AddStateToArtifacts < ActiveRecord::Migration[8.1]
  def change
    add_column :artifacts, :state, :jsonb, default: {}, null: false
  end
end
