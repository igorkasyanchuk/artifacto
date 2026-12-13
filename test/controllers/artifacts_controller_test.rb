require "test_helper"

class ArtifactsControllerTest < ActionDispatch::IntegrationTest
  HTML = "<!DOCTYPE html><html><body><p>wrapped</p></body></html>".freeze

  setup do
    @artifact = Artifact.create_from_source!(HTML, title: "Wrapped")
  end

  test "the wrapper page runs its own layout, with no Turbo on it" do
    get "/a/#{@artifact.slug}"

    assert_response :success
    # Its own entry point and stylesheet...
    assert_match %r{artifact[-.][\w.-]*\.js}, response.body
    assert_match %r{artifact[-.][\w.-]*\.css}, response.body
    # ...and nothing that runs or fetches Turbo next to a frame of foreign
    # JavaScript. The importmap manifest still names every pin — naming a module
    # is not importing it — so the assertions are about the entry point and the
    # preload list, which are what actually pull bytes.
    assert_match %r{<script type="module"[^>]*>import "artifact"</script>}, response.body
    assert_no_match %r{import "@hotwired/turbo-rails"}, response.body
    assert_no_match %r{modulepreload[^>]*turbo}, response.body
  end

  test "the wrapper carries the saved state for the frame, but not past a PIN" do
    @artifact.write_state!({ "card-1" => true })
    get "/a/#{@artifact.slug}"
    assert_includes response.body, %(data-wrapper-state-value="{&quot;card-1&quot;:true}")

    @artifact.update!(pin: "123456")
    get "/a/#{@artifact.slug}"
    assert_not_includes response.body, "card-1"
  end

  test "the landing page still gets the full application layout" do
    get "/"

    assert_response :success
    assert_match %r{application[-.][\w.-]*\.js}, response.body
    assert_not_includes response.body, "artifact.css"
  end

  test "the wrapper frames the content origin and never inlines the artifact" do
    get "/a/#{@artifact.slug}"

    assert_response :success
    assert_includes response.body, @artifact.content_url
    assert_not_includes response.body, "<p>wrapped</p>"
  end

  test "the wrapper carries the comment overlay and the slug its fetch needs" do
    get "/a/#{@artifact.slug}"

    assert_select "[data-wrapper-slug-value=?]", @artifact.slug
    assert_select "[data-wrapper-target=overlay]"
    assert_select "[data-action='wrapper#toggle']"
  end

  test "a locked artifact offers nothing to comment on until it is unlocked" do
    @artifact.update!(pin: "123456")

    get "/a/#{@artifact.slug}"
    assert_select "[data-wrapper-target=overlay]", false
    assert_select "[data-action='wrapper#toggle']", false
  end

  test "each render of an unlocked artifact hands out a fresh token" do
    @artifact.update!(pin: "123456")
    verifier = Rails.application.message_verifier(:artifact_pin)

    post "/a/#{@artifact.slug}/unlock", params: { pin: "123456" }
    arrived_with = request.query_parameters["k"] || response.location[/k=([^&]+)/, 1]
    # Same second, same expiry, same signature: step past it so a fresh token is
    # distinguishable from the one we arrived with.
    travel 1.second
    follow_redirect!

    handed_out = response.body[/data-wrapper-token-value="([^"]+)"/, 1]
    assert_equal @artifact.slug, verifier.verified(CGI.unescape(handed_out), purpose: :api)
    assert_not_equal CGI.unescape(arrived_with.to_s), handed_out,
      "the overlay holds this for as long as the page stays open, so it must not inherit the arriving token's remaining life"

    # Every checkbox ticked on a locked page is an API write with this token, so
    # it has to outlast the 10-minute unlock window; the frame never sees it.
    assert_not_includes response.body[/<iframe[^>]*>/], handed_out
    travel ArtifactsController::UNLOCK_WINDOW + 1.minute
    assert_equal @artifact.slug, verifier.verified(CGI.unescape(handed_out), purpose: :api)

    # ...which is why it opens the API and nothing else: as ?k= it would renew
    # itself forever, and the content zone would serve the locked page on it.
    assert_nil verifier.verified(CGI.unescape(handed_out))
    get "/a/#{@artifact.slug}", params: { k: CGI.unescape(handed_out) }
    assert_select "[data-wrapper-target=frame]", false
  end

  test "a pinned artifact asks for the PIN before framing anything" do
    @artifact.update!(pin: "123456")

    get "/a/#{@artifact.slug}"
    assert_response :success
    assert_not_includes response.body, "<iframe"

    post "/a/#{@artifact.slug}/unlock", params: { pin: "nope" }
    assert_response :unauthorized

    post "/a/#{@artifact.slug}/unlock", params: { pin: "123456" }
    assert_response :redirect
    follow_redirect!
    assert_includes response.body, "<iframe"
  end

  test "?fullscreen=1 opens the artifact with the bar already closed" do
    get "/a/#{@artifact.slug}?fullscreen=1"
    assert_select ".viewer.is-fullscreen"

    get "/a/#{@artifact.slug}?fullscreen=0"
    assert_select ".viewer.is-fullscreen", false

    get "/a/#{@artifact.slug}"
    assert_select ".viewer.is-fullscreen", false
  end

  test "full screen still says network is on" do
    @artifact.update!(allow_network: true)

    get "/a/#{@artifact.slug}?fullscreen=1"
    assert_select ".restore", text: /network on/
  end

  test "a locked artifact shows its PIN form in full, then goes full screen once unlocked" do
    @artifact.update!(pin: "123456")

    get "/a/#{@artifact.slug}?fullscreen=1"
    assert_select ".viewer.is-fullscreen", false
    assert_select "[data-wrapper-target=closeBar]", false

    post css_select(".center form").first["action"], params: { pin: "nope" }
    assert_response :unauthorized

    post css_select(".center form").first["action"], params: { pin: "123456" }
    follow_redirect!
    assert_select ".viewer.is-fullscreen"
  end

  test "reporting an artifact files it for review" do
    assert_difference "AbuseReport.count", 1 do
      post "/a/#{@artifact.slug}/report", params: { reason: "phishing" }
    end

    assert_redirected_to "/a/#{@artifact.slug}"

    # The viewer renders its own flash inside the .viewer column; the layout
    # must not add a second copy above it.
    follow_redirect!
    assert_select ".flash", count: 1
  end

  test "the frame is sandboxed by attribute, so the sandbox survives the frame navigating itself" do
    get "/a/#{@artifact.slug}"

    sandbox = css_select("iframe.frame").first["sandbox"]
    assert_includes sandbox.split, "allow-scripts"
    # Same-origin only when the artifact has an origin of its own to be same with.
    assert_equal Rails.configuration.x.content_host.present?, sandbox.split.include?("allow-same-origin")
    assert_not_includes sandbox.split, "allow-top-navigation"
    assert_not_includes sandbox.split, "allow-popups"
  end
end
