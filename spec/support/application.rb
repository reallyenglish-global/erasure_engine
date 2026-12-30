# frozen_string_literal: true

# The application the engine is tested in: learners take courses, a course
# collects events, learners comment in shared threads and pay.
class Learner < ApplicationRecord
  has_one_attached :avatar
end

class Course < ApplicationRecord; end
class Event < ApplicationRecord; end
class Comment < ApplicationRecord; end
class Payment < ApplicationRecord; end

class Lesson < ApplicationRecord
  has_one_attached :audio
end

module Fixtures
  module_function

  # Everything the application decided about a learner's data. Steps run in
  # this order, so rows that point at other rows come first.
  def manifest(&extra)
    ErasureEngine::Manifest.define do
      subject 'learners'
      files 'Learner', :avatar
      shared_files 'Lesson', :audio
      erase 'events', where: 't.course_id IN (SELECT id FROM courses WHERE learner_id = :id)'
      erase 'courses', where: 't.learner_id = :id'
      scrub 'comments', where: 't.learner_id = :id', set: { body: '' }
      scrub 'learners', where: 't.id = :id', reviewed: %w[locale],
                        set: { name: nil, phone: nil, email: sql("'erased-' || t.id || '@erased.invalid'") }
      keep 'payments', where: 't.learner_id = :id', reason: 'statutory', reviewed: %w[payer_name]
      shared 'lessons'
      shared 'active_storage_blobs', reviewed: %w[filename service_name]
      shared 'active_storage_variant_records'
      instance_eval(&extra) if extra
    end
  end

  # A learner with two courses, events in each, a comment, a payment, an avatar.
  def learner(name)
    learner = Learner.create!(name: name, email: "#{name.downcase}@example.com", phone: '0100', locale: 'ja')
    2.times do
      course = Course.create!(learner_id: learner.id)
      3.times { Event.create!(course_id: course.id, kind: 'answer') }
    end
    Comment.create!(learner_id: learner.id, body: "#{name} wrote this")
    Payment.create!(learner_id: learner.id, payer_name: name, amount: 100)
    learner.avatar.attach(io: StringIO.new("#{name} face"), filename: "#{name}.png")
    learner
  end

  # Every row of the application as plain values, to compare before and after.
  def rows(table, where = 'TRUE')
    ApplicationRecord.connection.select_all("SELECT * FROM #{table} WHERE #{where} ORDER BY id").to_a
  end
end
