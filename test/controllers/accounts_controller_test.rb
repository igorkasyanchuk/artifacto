require "test_helper"

class AccountsControllerTest < ActionDispatch::IntegrationTest
  test "needs a signed-in user" do
    get account_path
    assert_redirected_to new_user_session_path

    assert_no_difference "ApiToken.count" do
      post account_tokens_path, params: { name: "x" }
    end
    assert_redirected_to new_user_session_path
  end

  test "a token is shown once and stored as a digest" do
    sign_in users(:member)
    post account_tokens_path, params: { name: "laptop" }
    follow_redirect!

    token = css_select(".result code").text
    assert_match(/\Aart_[A-Za-z0-9]{32}\z/, token)
    assert_equal "laptop", ApiToken.authenticate(token).name
    assert_not_includes ApiToken.last.attributes.values, token

    get account_path
    assert_select "form.token-form[data-turbo=false]", 1, "a Turbo reload would spend the flash unseen"
    assert_select ".result", false
    assert_not_includes response.body, token
  end

  test "a token needs a name" do
    sign_in users(:member)

    assert_no_difference "ApiToken.count" do
      post account_tokens_path, params: { name: "  " }
    end
    assert_match "Name can't be blank", flash[:alert]
  end

  test "only the owner can revoke a token" do
    token = users(:admin).api_tokens.create!(name: "ci")

    sign_in users(:member)
    delete account_token_path(token)
    assert_response :not_found
    assert ApiToken.exists?(token.id)

    sign_in users(:admin)
    delete account_token_path(token)
    assert_nil ApiToken.authenticate(token.plaintext)
  end
end
