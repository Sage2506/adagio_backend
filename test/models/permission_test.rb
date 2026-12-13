require "test_helper"

class PermissionTest < ActiveSupport::TestCase
  test "keys and categories must be valid and unique" do
    permission = Permission.new(key: "Bad-Key", name: "Test", category: "other")
    assert_not permission.valid?
    assert permission.errors[:key].any?
    assert permission.errors[:category].any?
    permission.key = "create_order"
    permission.category = "orders"
    assert_not permission.valid?
    assert permission.errors[:key].any?
  end

  test "inactive grants are not effective and permissions cannot be destroyed" do
    assert_not_includes users(:regular).permission_keys, "inactive_action"
    assert_not permissions(:inactive).destroy
  end
end
