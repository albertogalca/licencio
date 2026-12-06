# Every list of records: one header row, rows from the block, and the pager under it when
# the list runs past a page. A header given as [label, :num] heads a column of figures,
# whose cells take the matching cell-num class.
class Ui::TableComponent < ViewComponent::Base
  Column = Data.define(:label, :numeric)

  def initialize(headers:, pagination: nil)
    @columns = headers.map { |label, kind = nil| Column.new(label, kind == :num) }
    @pagination = pagination
  end
end
