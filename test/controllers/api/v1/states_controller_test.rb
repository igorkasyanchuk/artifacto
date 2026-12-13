require "test_helper"

class Api::V1::StatesControllerTest < ActionDispatch::IntegrationTest
  HTML = %(<!DOCTYPE html><html><body><input type="checkbox" data-artifacto="card-1"></body></html>).freeze

  setup do
    @artifact = Artifact.create_from_source!(HTML, title: "Checklist")
    @token = @artifact.edit_token
    @path = "/api/v1/artifacts/#{@artifact.slug}/state"
  end

  def write(method, state, headers: {})
    send method, @path, params: { state: state }.to_json,
                        headers: { "Content-Type" => "application/json" }.merge(headers)
  end

  def owner = { "Authorization" => "Bearer #{@token}" }

  test "a reader's changes merge key by key, null removes one, and anyone can read them back" do
    write :patch, { "card-1" => true, "note" => "call Dana" }
    assert_response :success

    write :patch, { "card-2" => true, "note" => nil, "tags" => [], "rank" => 3.5, "meta" => { "by" => "me" } }
    assert_response :success
    expected = { "card-1" => true, "card-2" => true, "tags" => [], "rank" => 3.5, "meta" => { "by" => "me" } }
    assert_equal expected, response.parsed_body["state"]

    get @path
    assert_response :success
    assert_equal expected, response.parsed_body["state"]
  end

  test "replacing the whole state takes the edit token" do
    write :patch, { "old-key" => true }

    write :put, { "new-key" => true }
    assert_response :unauthorized

    write :put, { "new-key" => true }, headers: owner
    assert_response :success
    assert_equal({ "new-key" => true }, @artifact.reload.state)
  end

  test "state survives a PUT of the body, and saving it leaves the body's ETag alone" do
    write :patch, { "card-1" => true }
    etag = @artifact.reload.etag

    write :patch, { "card-2" => true }
    assert_equal etag, @artifact.reload.etag, "a state write is not a new version of the page"

    put "/api/v1/artifacts/#{@artifact.slug}", params: { source: HTML.sub("card-1", "card-9") }, headers: owner
    assert_response :success
    assert_equal({ "card-1" => true, "card-2" => true }, @artifact.reload.state)
  end

  test "malformed writes are refused in JSON" do
    patch @path, params: { state: { "x" => "1" } }
    assert_response :unprocessable_entity, "a form post is not JSON"

    write :patch, [ 1, 2 ]
    assert_response :unprocessable_entity
    assert_match "JSON object", response.parsed_body["error"]

    write :patch, { "" => true }
    assert_response :unprocessable_entity

    write :patch, { "k" * (Artifact::MAX_STATE_KEY + 1) => true }
    assert_response :unprocessable_entity

    write :patch, { "big" => "x" * Artifact::MAX_STATE_BYTES }
    assert_response :unprocessable_entity
    assert_match "exceed", response.parsed_body["error"]

    write :patch, { "huge" => "x" * Api::V1::StatesController::MAX_BODY_BYTES }
    assert_response 413
    assert_match "exceed", response.parsed_body["error"]

    assert_equal({}, @artifact.reload.state)
  end

  test "a PIN gates the state like everything else derived from the page" do
    @artifact.update!(pin: "123456")

    get @path
    assert_response :unauthorized
    write :patch, { "card-1" => true }
    assert_response :unauthorized

    token = Rails.application.message_verifier(:artifact_pin).generate(@artifact.slug, expires_in: 10.minutes, purpose: :api)
    patch "#{@path}?t=#{token}", params: { state: { "card-1" => true } }.to_json,
                                 headers: { "Content-Type" => "application/json" }
    assert_response :success

    get @path, headers: owner
    assert_equal({ "card-1" => true }, response.parsed_body["state"])
  end

  test "state follows the artifact's own availability" do
    @artifact.update_column(:expires_at, 1.hour.ago)
    get @path
    assert_response :gone

    get "/api/v1/artifacts/nope/state"
    assert_response :not_found
  end
end
