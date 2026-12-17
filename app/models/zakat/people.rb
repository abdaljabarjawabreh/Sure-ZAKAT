# The Zakat of a family, person by person: the user, the dependants looked
# after, and members with their own login who chose to share their totals.
#
# Each is judged on their own wealth, nisab and year, as Zakat::Refresh last
# worked it out. Only what is owed is added up: the wealth of two people is
# never put together to reach one nisab.
class Zakat::People
  Person = Data.define(:name, :relation, :dependant, :wealth, :nisab_reached, :cycle, :due, :expected, :can_pay, :payable, :last_paid_on, :exempt, :held)

  def initialize(user, tracker:)
    @user = user
    @tracker = tracker
  end

  def list = @list ||= [ person(@user, @tracker, relation: "self") ] + dependants + members

  # An unknown balance is not zero. Keep other people's figures available
  # without presenting a partial sum as the family's total.
  def incomplete? = list.any?(&:held)

  def total_due = incomplete? ? nil : list.sum(0.to_d, &:due)

  def total_expected = incomplete? ? nil : list.sum(0.to_d, &:expected)

  private
    def dependants
      @user.zakat_dependants.by_name.map do |dependant|
        person(dependant, Zakat::Tracker.new(dependant), relation: dependant.relation, dependant: dependant)
      end
    end

    # Read as they last were: Zakat::Refresh works their years out for them.
    def members
      @user.family.users.where(active: true).where.not(id: @user.id).select { |u| u.zakat_settings.enabled? && u.zakat_settings.shared_with_family? }
           .sort_by(&:display_name).map { |member| person(member, Zakat::Tracker.new(member), relation: "member") }
    end

    def person(holder, tracker, relation:, dependant: nil)
      exempt = dependant&.exempt? || false
      held = !exempt && tracker.held?
      payable = exempt || held ? 0.to_d : tracker.payable_remaining
      Person.new(
        name: dependant ? dependant.name : holder.display_name, relation: relation, dependant: dependant,
        wealth: (tracker.calculator.net_wealth unless held), nisab_reached: (tracker.calculator.nisab_reached? unless held),
        cycle: (tracker.open_cycle unless exempt || held), exempt: exempt, held: held,
        due: (exempt ? 0.to_d : tracker.remaining_due unless held),
        expected: (exempt ? 0.to_d : tracker.expected_amount unless held),
        can_pay: payable.positive?, payable: payable,
        last_paid_on: holder.zakat_cycles.paid.maximum(:paid_on)
      )
    end
end
