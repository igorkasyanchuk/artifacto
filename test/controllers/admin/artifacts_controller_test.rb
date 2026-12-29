require "test_helper"

class Admin::ArtifactsControllerTest < ActionDispatch::IntegrationTest
  HTML = "<!DOCTYPE html><html><body><p>card</p></body></html>".freeze

  setup { sign_in users(:admin) }

  test "cards preview what can be shown, without scripts, and say why for the rest" do
    open = Artifact.create_from_source!(HTML, title: "Open", user: users(:member))
    Artifact.create_from_source!(HTML, title: "Locked", pin: "123456")
    Artifact.create_from_source!(HTML, title: "Gone").update_column(:expires_at, 1.day.ago)
    Artifact.create_from_source!(HTML, title: "Bad").update_column(:blocked_at, Time.current)

    get admin_artifacts_path

    assert_response :success
    assert_select ".card", 4
    assert_select ".card iframe[sandbox=''][loading=lazy]", 1
    assert_select ".card iframe[src*=?]", "#{open.slug}"
    assert_select ".thumb", text: /PIN locked/
    assert_select ".thumb", text: /expired/
    assert_select ".thumb", text: /blocked/
    assert_select ".card", text: /member@example\.com/
  end

  test "reported artifacts come first, once each, in both views" do
    artifact = Artifact.create_from_source!(HTML, title: "Reported")
    2.times { artifact.abuse_reports.create!(reason: "spam") }

    get admin_artifacts_path
    assert_select "h2", "Reported (1)"

    get admin_artifacts_path(view: "table")
    assert_response :success
    assert_select "h2", "Reported (1)"
    assert_select "iframe", false
    assert_select "td", "Reported", 2
  end

  test "block and delete still work from either view" do
    blocked, deleted = Array.new(2) { |i| Artifact.create_from_source!("#{HTML}#{i}") }

    post block_admin_artifact_path(blocked.slug)
    assert blocked.reload.blocked?

    table = admin_artifacts_url(view: "table")
    delete admin_artifact_path(deleted.slug), headers: { "Referer" => table }
    assert_not Artifact.exists?(deleted.id)
    assert_redirected_to table
  end
end
