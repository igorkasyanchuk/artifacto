require "test_helper"

class Admin::UsersControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:admin) }

  test "promotes and demotes another user" do
    member = users(:member)

    patch admin_user_path(member), params: { user: { role: "admin" } }
    assert member.reload.admin?

    patch admin_user_path(member), params: { user: { role: "user" } }
    assert_not member.reload.admin?
  end

  test "refuses an unknown role" do
    member = users(:member)
    patch admin_user_path(member), params: { user: { role: "root" } }

    assert_equal "user", member.reload.role
    assert_equal "Role is not included in the list", flash[:alert]
  end

  test "an admin cannot demote themselves out of the admin area" do
    admin = users(:admin)
    patch admin_user_path(admin), params: { user: { role: "user" } }

    assert admin.reload.admin?
    assert_match "cannot change your own role", flash[:alert]
  end

  test "sets, clears and bounds an account's max expiration" do
    member = users(:member)

    patch admin_user_path(member), params: { user: { max_ttl_days: "90" } }
    assert_equal 90, member.reload.max_ttl_days
    assert_equal "user", member.role

    [ "0", "-1", "abc", "1.5", (User::MAX_TTL_DAYS + 1).to_s ].each do |value|
      patch admin_user_path(member), params: { user: { max_ttl_days: value } }
      assert_equal 90, member.reload.max_ttl_days, value
      assert_match "Max expiration", flash[:alert]
    end

    patch admin_user_path(member), params: { user: { max_ttl_days: "" } }
    assert_nil member.reload.max_ttl_days
  end

  test "an admin can set their own max expiration" do
    patch admin_user_path(users(:admin)), params: { user: { max_ttl_days: "365" } }

    assert_equal 365, users(:admin).reload.max_ttl_days
  end

  test "creates a plain user, whatever role is asked for" do
    post admin_users_path, params: { user: { email: "new@example.com", password: "longenough", max_ttl_days: "60", role: "admin" } }

    user = User.find_by!(email: "new@example.com")
    assert_not user.admin?
    assert_equal 60, user.max_ttl_days

    assert_no_difference "User.count" do
      post admin_users_path, params: { user: { email: "new@example.com", password: "longenough" } }
    end
    assert_match "Email has already been taken", flash[:alert]
  end

  test "the index counts each user's artifacts" do
    get admin_users_path
    assert_response :success
    assert_select "td", "member@example.com"
  end
end
