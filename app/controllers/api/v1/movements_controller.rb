class Api::V1::MovementsController < ApplicationController
  include Pagy::Method
  require "fast_excel"

  def index
    category = params[:category]
    unless category.nil? || (category.is_a?(String) && (category.empty? || category == "mensualidad" || categories.include?(category)))
      return render json: { error: "Invalid movement category." }, status: :unprocessable_entity
    end

    movements = movement_scope
    if category == "mensualidad"
      movements = movements.where("payments.category IS NULL")
    elsif category.present?
      conditions = []
      if AdditionalIncome.categories.key?(category)
        conditions << Payment.sanitize_sql_array([ "(movement_type = ? AND payments.category = ?)", "additional_income", AdditionalIncome.categories.fetch(category) ])
      end
      if Expense.categories.key?(category)
        conditions << Payment.sanitize_sql_array([ "(movement_type = ? AND payments.category = ?)", "expense", Expense.categories.fetch(category) ])
      end
      movements = movements.where(conditions.join(" OR "))
    end
    return render_excel(movements) if params[:export] == "excel"

    pagy, records = pagy(:offset, movements)
    render json: {
      data: records.map { |record| movement_data(record) },
      links: pagy.urls_hash,
      pages: pagy.data_hash(data_keys: [ :series ])[:series].map { |item| item == :gap ? item : item.to_i },
      total: pagy.count,
      categories: categories
    }
  end

  private

    def categories
      (AdditionalIncome.categories.keys | Expense.categories.keys).sort
    end

    def movement_scope
      union = <<~SQL
        SELECT payments.id, 'payment' AS movement_type,
          COALESCE(payments.paid_at::date, payments.created_at::date) AS movement_date,
          payments.created_at, payments.quantity AS amount, NULL::text AS description,
          NULL::integer AS category, payments.payment_method, payments.reference,
          concat_ws(' ', alumns.name, alumns.last_name) AS student_name
        FROM payments INNER JOIN alumns ON alumns.id = payments.alumn_id
        UNION ALL
        SELECT id, 'additional_income', COALESCE(date, created_at::date), created_at,
          amount, description, category, payment_method, NULL::text, NULL::text
        FROM additional_incomes
        UNION ALL
        SELECT id, 'expense', COALESCE(date, created_at::date), created_at,
          amount, description, category, payment_method, NULL::text, NULL::text
        FROM expenses
      SQL

      Payment.unscoped.from("(#{union}) AS payments")
        .order(Arel.sql("movement_date DESC, created_at DESC, movement_type ASC, id DESC"))
    end

    def movement_data(record)
      type = record.attributes.fetch("movement_type")
      category = case type
      when "additional_income" then AdditionalIncome.categories.key(record.attributes["category"])
      when "expense" then Expense.categories.key(record.attributes["category"])
      end

      {
        id: record.id,
        type: type,
        date: record.attributes.fetch("movement_date"),
        description: record.attributes["description"],
        category: category,
        payment_method: record.payment_method,
        amount: record.attributes.fetch("amount"),
        reference: record.reference,
        student_name: record.attributes["student_name"]
      }
    end

    def render_excel(movements)
      workbook = FastExcel.open(constant_memory: true)
      worksheet = workbook.add_worksheet("Movements")
      worksheet.append_row([ "Date", "Type", "Student", "Description", "Category", "Payment Method", "Reference", "Amount" ], workbook.bold_format)
      movements.each do |record|
        movement = movement_data(record)
        worksheet.append_row([
          movement[:date].to_s, movement[:type], movement[:student_name], movement[:description],
          movement[:category], movement[:payment_method], movement[:reference],
          movement[:type] == "expense" ? -movement[:amount].to_f : movement[:amount].to_f
        ])
      end
      workbook.close

      send_data workbook.read_string,
        filename: "movements.xlsx",
        type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        disposition: "attachment"
    end
end
