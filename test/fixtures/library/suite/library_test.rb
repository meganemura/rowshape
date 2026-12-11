# frozen_string_literal: true

require_relative "test_helper"

# Tests of the library app that make their rows in the test, through the
# models, insert_all, and SQL, and roll them back.
class LibraryTest < ActiveSupport::TestCase
  def test_a_new_member_has_no_fines
    member = Member.create!(name: "Kai", plan: "plus")
    assert_equal 0, member.fines_cents
  end

  def test_a_returned_loan_counts_its_days
    member = Member.create!(name: "Rio", plan: "basic")
    loan = member.loans.create!(title: "Moby Dick")
    travel 2.days
    loan.return!
    assert_equal 2, member.days_borrowed.round
  end

  def test_a_member_with_two_loans_out_cannot_close
    member = Member.create!(name: "Ao", plan: "basic")
    now = Time.current
    Loan.insert_all([{member_id: member.id, title: "Ulysses", renewals: 3, lost: false, borrowed_at: now, created_at: now, updated_at: now}] * 2)
    assert_raises(ActiveRecord::RecordNotSaved) { member.close! }
  end

  def test_a_closed_member_stays_closed
    member = Member.create!(name: "Mio", plan: "plus")
    Member.connection.execute("UPDATE members SET status = 'closed' WHERE id = #{member.id}")
    assert_predicate member.reload, :closed?
  end

  # The row of a gap line, planted as the skill's step 5 plants it.
  def test_a_member_with_an_empty_name_is_listed
    member = Rowshape.plant(Member, {"name" => "", "plan" => "plus", "status" => "active", "fines_cents" => 1, "preferences" => {"a" => nil, "b" => nil}, "created_at" => "2000-01-01T00:00:00Z", "updated_at" => "2000-01-01T00:00:00Z", "deleted_at" => nil})
    assert_includes Member.order(:name).map(&:name), member.name
  end
end
