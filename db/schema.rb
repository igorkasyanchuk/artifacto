# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_29_100000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "abuse_reports", force: :cascade do |t|
    t.bigint "artifact_id", null: false
    t.datetime "created_at", null: false
    t.text "details"
    t.datetime "handled_at"
    t.string "reason", null: false
    t.string "reporter_ip_hash"
    t.datetime "updated_at", null: false
    t.index ["artifact_id"], name: "index_abuse_reports_on_artifact_id"
  end

  create_table "api_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "name", null: false
    t.string "token_digest", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_api_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_tokens_on_user_id"
  end

  create_table "artifacts", force: :cascade do |t|
    t.boolean "allow_network", default: false, null: false
    t.datetime "blocked_at"
    t.integer "byte_size", null: false
    t.binary "content", null: false
    t.datetime "created_at", null: false
    t.text "creator_ip"
    t.string "creator_ip_hash"
    t.string "edit_token_digest", null: false
    t.datetime "expires_at", null: false
    t.string "format", default: "html", null: false
    t.string "pin_digest"
    t.string "sha256", null: false
    t.string "slug", null: false
    t.jsonb "state", default: {}, null: false
    t.string "title"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.integer "view_count", default: 0, null: false
    t.index ["creator_ip_hash"], name: "index_artifacts_on_creator_ip_hash"
    t.index ["expires_at"], name: "index_artifacts_on_expires_at"
    t.index ["slug"], name: "index_artifacts_on_slug", unique: true
    t.index ["user_id"], name: "index_artifacts_on_user_id"
  end

  create_table "blocked_hashes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "kind", default: "artifact", null: false
    t.string "reason"
    t.string "sha256", null: false
    t.index ["sha256"], name: "index_blocked_hashes_on_sha256", unique: true
  end

  create_table "comments", force: :cascade do |t|
    t.float "anchor_x"
    t.float "anchor_y"
    t.bigint "artifact_id", null: false
    t.string "author"
    t.string "author_ip_hash"
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.text "quote"
    t.string "selector", null: false
    t.datetime "updated_at", null: false
    t.index ["artifact_id", "created_at"], name: "index_comments_on_artifact_id_and_created_at"
    t.index ["artifact_id"], name: "index_comments_on_artifact_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.datetime "remember_created_at"
    t.string "role", default: "user", null: false
    t.datetime "updated_at", null: false
    t.integer "max_ttl_days"
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "abuse_reports", "artifacts", on_delete: :cascade
  add_foreign_key "api_tokens", "users", on_delete: :cascade
  add_foreign_key "artifacts", "users", on_delete: :nullify
  add_foreign_key "comments", "artifacts", on_delete: :cascade
end
