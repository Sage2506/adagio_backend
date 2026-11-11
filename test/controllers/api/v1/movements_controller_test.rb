require "test_helper"
require "open3"
require "nokogiri"
require "tempfile"

class Api::V1::MovementsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @payment = Payment.create!(alumn: alumns(:one), quantity: 75, paid_at: "2030-01-03T12:00:00Z", payment_method: :transfer, reference: "PAY-1")
    @income = AdditionalIncome.create!(amount: 100, date: "2030-01-02", category: :events, payment_method: :cash, description: "Event")
    @expense = Expense.create!(amount: 12.5, date: "2030-01-01", category: :rent, payment_method: :card, description: "Rent")
  end

  test "combines transaction types ordered by transaction date with their details" do
    get api_v1_movements_url

    assert_response :success
    movements = response.parsed_body.fetch("data")
    assert_equal %w[payment additional_income expense], movements.first(3).map { |movement| movement.fetch("type") }
    assert_equal [ @payment.id, @income.id, @expense.id ], movements.first(3).map { |movement| movement.fetch("id") }
    assert_equal "2030-01-03", movements[0]["date"]
    assert_equal "MyString MyString", movements[0]["student_name"]
    assert_equal "PAY-1", movements[0]["reference"]
    assert_equal "transfer", movements[0]["payment_method"]
    assert_equal "events", movements[1]["category"]
    assert_equal "rent", movements[2]["category"]
    assert_equal BigDecimal("12.5"), movements[2]["amount"].to_d
  end

  test "paginates the combined list with stable ordering for ties" do
    12.times do |index|
      AdditionalIncome.create!(amount: index + 1, date: "2031-02-01", category: :other, payment_method: :cash, created_at: "2031-02-02T00:00:00Z")
    end

    get api_v1_movements_url
    assert_response :success
    first = response.parsed_body
    assert_equal 10, first.fetch("data").length
    assert_equal Payment.count + AdditionalIncome.count + Expense.count, first.fetch("total")
    assert first.fetch("links").fetch("next").present?

    get api_v1_movements_url, params: { page: { page: 2 } }
    assert_response :success
    second = response.parsed_body.fetch("data")
    ids = (first.fetch("data") + second).select { |movement| movement["date"] == "2031-02-01" }.map { |movement| movement["id"] }
    assert_equal 12, ids.uniq.length
    assert_equal ids.sort.reverse, ids
  end

  test "falls back to the creation date when a transaction date is missing" do
    @payment.update_columns(paid_at: nil, created_at: Time.utc(2032, 1, 4))
    @income.update_columns(date: nil, created_at: Time.utc(2032, 1, 3))
    @expense.update_columns(date: nil, created_at: Time.utc(2032, 1, 2))
    get api_v1_movements_url

    assert_response :success
    assert_equal %w[2032-01-04 2032-01-03 2032-01-02], response.parsed_body.fetch("data").first(3).map { |movement| movement["date"] }
  end

  test "filters all uncategorized movements before pagination" do
    @income.update_columns(category: nil)
    @expense.update_columns(category: nil)
    12.times do |index|
      Payment.create!(alumn: alumns(:one), quantity: index + 1, paid_at: "2031-02-01")
    end
    get api_v1_movements_url, params: { category: "mensualidad" }

    assert_response :success
    first_page = response.parsed_body
    assert_equal Payment.count + 2, first_page.fetch("total")
    assert_equal 10, first_page.fetch("data").length
    assert first_page.fetch("data").all? { |movement| movement["category"].nil? }
    assert_includes first_page.fetch("categories"), "rent"
    assert_includes first_page.fetch("links").fetch("next"), "category=mensualidad"

    get api_v1_movements_url, params: { category: "mensualidad", page: { page: 2 } }
    assert_response :success
    second_page = response.parsed_body.fetch("data")
    assert_includes second_page.map { |movement| movement["type"] }, "additional_income"
    assert_includes second_page.map { |movement| movement["type"] }, "expense"
    assert second_page.all? { |movement| movement["category"].nil? }
  end

  test "filters named categories by type rather than shared enum integers" do
    other_income = AdditionalIncome.create!(amount: 10, date: "2031-01-01", category: :other, payment_method: :cash)
    other_expense = Expense.create!(amount: 15, date: "2031-01-02", category: :other, payment_method: :cash)

    get api_v1_movements_url, params: { category: "other" }
    assert_response :success
    assert_equal [ [ "expense", other_expense.id ], [ "additional_income", other_income.id ] ],
      response.parsed_body.fetch("data").map { |movement| [ movement["type"], movement["id"] ] }

    get api_v1_movements_url, params: { category: "rent" }
    assert_response :success
    assert_equal [ [ "expense", @expense.id ] ], response.parsed_body.fetch("data").map { |movement| [ movement["type"], movement["id"] ] }
  end

  test "rejects invalid categories" do
    get api_v1_movements_url, params: { category: "invalid" }
    assert_response :unprocessable_entity
    assert_equal "Invalid movement category.", response.parsed_body.fetch("error")
  end

  test "exports all filtered movements without pagination" do
    12.times do |index|
      Payment.create!(alumn: alumns(:one), quantity: index + 1, paid_at: "2031-02-01")
    end
    get api_v1_movements_url, params: { category: "mensualidad", export: "excel", page: { page: 2 } }
    assert_response :success

    Tempfile.create([ "movements-filtered", ".xlsx" ]) do |file|
      file.binmode
      file.write(response.body)
      file.flush
      xml, status = Open3.capture2("unzip", "-p", file.path, "xl/worksheets/sheet1.xml")
      assert status.success?
      rows = Nokogiri::XML(xml).xpath("//*[local-name()='row']")
      assert_equal Payment.count + 1, rows.length
      types = rows.drop(1).map { |row| row.xpath(".//*[local-name()='v' or local-name()='t']").map(&:text)[1] }
      assert_equal [ "payment" ], types.uniq
    end
  end

  test "exports all movements in the same order with negative expenses regardless of page" do
    12.times do |index|
      AdditionalIncome.create!(amount: index + 1, date: "2031-02-01", category: :other, payment_method: :cash)
    end
    get api_v1_movements_url
    first_page = response.parsed_body.fetch("data")
    get api_v1_movements_url, params: { page: { page: 2 } }
    all_movements = first_page + response.parsed_body.fetch("data")

    get api_v1_movements_url, params: { export: "excel", page: { page: 2 } }
    assert_response :success
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", response.media_type
    assert_includes response.headers["Content-Disposition"], "movements.xlsx"

    Tempfile.create([ "movements", ".xlsx" ]) do |file|
      file.binmode
      file.write(response.body)
      file.flush
      xml, status = Open3.capture2("unzip", "-p", file.path, "xl/worksheets/sheet1.xml")
      assert status.success?
      document = Nokogiri::XML(xml)
      rows = document.xpath("//*[local-name()='row']")
      assert_equal Payment.count + AdditionalIncome.count + Expense.count + 1, rows.length
      values = rows.map { |row| row.xpath(".//*[local-name()='v' or local-name()='t']").map(&:text) }
      assert_equal all_movements.map { |movement| [ movement["date"], movement["type"] ] }, values.drop(1).map { |row| row.first(2) }
      expense_row = values.find { |row| row.include?("Rent") }
      assert_includes expense_row, "-12.5"
    end
  end

  test "requires authentication for listing and export" do
    CognitoAuth.stub :verify_token, ->(_token) { raise JWT::DecodeError, "invalid" } do
      get api_v1_movements_url
      assert_response :unauthorized
      get api_v1_movements_url, params: { export: "excel" }
      assert_response :unauthorized
    end
  end
end
