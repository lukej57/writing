# Runs the example models on real Active Record, without a Rails app.
# The mailer and the payroll client are recording stand-ins for the real ones.

require "active_record"
require "minitest/autorun"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false

ActiveRecord::Schema.define do
  create_table :employees do |t|
    t.string :name
    t.string :region
    t.decimal :hours_per_day, precision: 6, scale: 2
    t.decimal :leave_balance, precision: 8, scale: 2
  end

  create_table :leave_requests do |t|
    t.references :employee
    t.references :approved_by
    t.date :starts_on
    t.date :ends_on
    t.string :status, default: "pending"
    t.datetime :approved_at
  end

  create_table :public_holidays do |t|
    t.date :date
    t.string :region
  end

  create_table :blackout_periods do |t|
    t.string :name
    t.date :starts_on
    t.date :ends_on
  end
end

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
end

class Employee < ApplicationRecord
end

class PublicHoliday < ApplicationRecord
end

class BlackoutPeriod < ApplicationRecord
end

class LeaveMailer
  Message = Struct.new(:name, :args) do
    def deliver_later
      LeaveMailer.deliveries << self
    end
  end

  def self.deliveries
    @deliveries ||= []
  end

  def self.method_missing(name, *args)
    Message.new(name, args)
  end

  def self.respond_to_missing?(*)
    true
  end
end

class PayrollClient
  def self.pushes
    @pushes ||= []
  end

  def push_leave(request)
    self.class.pushes << [request]
  end

  def push_leave_batch(requests)
    self.class.pushes << requests
  end
end

module QueryCounter
  def self.count(pattern)
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:sql].match?(pattern) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end
end
