# Accounts can publish now: a token names the account behind an API upload, and the
# account carries its own ceiling on how long an artifact may live. A null ceiling
# means the one everybody else gets, Artifact::TTL_DAYS.
class AddApiTokensAndUserTtl < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :max_ttl_days, :integer

    create_table :api_tokens do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :token_digest, null: false, index: { unique: true }
      t.datetime :last_used_at
      t.timestamps
    end
  end
end
