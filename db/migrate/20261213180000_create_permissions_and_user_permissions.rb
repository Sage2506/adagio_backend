class CreatePermissionsAndUserPermissions < ActiveRecord::Migration[8.1]
  def up
    create_table :permissions do |t|
      t.string :key, null: false
      t.string :name, null: false
      t.string :category, null: false
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_index :permissions, :key, unique: true

    create_table :user_permissions do |t|
      t.references :user, null: false, foreign_key: true
      t.references :permission, null: false, foreign_key: true
      t.boolean :granted, null: false, default: false
      t.timestamps
    end
    add_index :user_permissions, [ :user_id, :permission_id ], unique: true

    # Legacy receptionists (2) and teachers (3) become users, never super-admins.
    execute "UPDATE users SET role = 0 WHERE role IN (2, 3)"

    execute <<~SQL
      INSERT INTO permissions (key, name, category, is_active, created_at, updated_at)
      VALUES
        ('create_order', 'Create order', 'orders', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('delete_order', 'Delete order', 'orders', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('edit_alumn', 'Edit alumn', 'academics', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('flag_late_payer', 'Flag late payer', 'finance', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('manage_other_users_permissions', 'Manage user permissions', 'users', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('create_permission', 'Create permission', 'users', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
        ('deactivate_permission', 'Deactivate permission', 'users', true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL

    # Only existing admins receive active permissions at migration time.
    # Future permissions and super-admins are never automatically granted.
    execute <<~SQL
      INSERT INTO user_permissions (user_id, permission_id, granted, created_at, updated_at)
      SELECT users.id, permissions.id, true, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM users CROSS JOIN permissions
      WHERE users.role = 1 AND permissions.is_active = true
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Legacy role conversion cannot be reversed safely"
  end
end
