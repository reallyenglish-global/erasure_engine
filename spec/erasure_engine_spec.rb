# frozen_string_literal: true

RSpec.describe ErasureEngine do
  let(:db) { ApplicationRecord.connection }
  let(:manifest) { Fixtures.manifest }
  let(:ann) { Fixtures.learner('Ann') }
  let(:bob) { Fixtures.learner('Bob') }
  let(:due) { 1.day.ago }

  def request(learner = ann, not_before: due, ref: 'r-1')
    described_class.request!(ref: ref, subject_id: learner.id, not_before: not_before, manifest: manifest)
  end

  def erase(request, manifest: self.manifest, **)
    ErasureEngine::Eraser.new(request, manifest: manifest, **).run
  end

  # A database error that quotes personal data, as real ones do.
  def refuse_to_delete_courses
    db.execute(<<~SQL.squish)
      CREATE FUNCTION refuse() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'cannot delete course of ann@example.com'; END $$;
      CREATE TRIGGER refuse BEFORE DELETE ON courses FOR EACH ROW EXECUTE FUNCTION refuse()
    SQL
  end

  def events(ref = 'r-1') = ErasureReceipt.where(ref: ref).order(:id).pluck(:event)

  def bobs_data
    courses = "learner_id = #{bob.id}"
    { learner: Fixtures.rows('learners', "id = #{bob.id}"), courses: Fixtures.rows('courses', courses),
      events: Fixtures.rows('events', "course_id IN (SELECT id FROM courses WHERE #{courses})"),
      comments: Fixtures.rows('comments', courses), payments: Fixtures.rows('payments', courses),
      avatar: bob.avatar.download }
  end

  describe 'erasing one person' do
    it 'removes what the manifest says and nothing of anybody else' do
      ann
      before = bobs_data
      lesson = Lesson.create!(title: 'Shared')

      expect(erase(request)).to eq('erased')

      expect(Fixtures.rows('learners', "id = #{ann.id}")).to eq(
        [{ 'id' => ann.id, 'name' => nil, 'phone' => nil, 'locale' => 'ja', 'email' => "erased-#{ann.id}@erased.invalid" }]
      )
      expect(Course.where(learner_id: ann.id)).to be_empty
      expect(Event.count).to eq(6)
      expect(Comment.where(learner_id: ann.id).pluck(:body)).to eq([''])
      expect(Payment.where(learner_id: ann.id).pluck(:payer_name)).to eq(['Ann'])
      expect(bobs_data).to eq(before)
      expect(lesson.reload.title).to eq('Shared')
    end

    it 'deletes the files and leaves the files of others' do
      key = ann.avatar.blob.key
      path = ActiveStorage::Blob.service.path_for(key)
      bob
      expect(File).to exist(path)

      erase(request)

      expect(File).not_to exist(path)
      expect(ActiveStorage::Blob.where(key: key)).to be_empty
      expect(bob.reload.avatar.download).to eq('Bob face')
    end

    it 'keeps a file that another record still uses' do
      lesson = Lesson.create!(title: 'Shared')
      lesson.audio.attach(ann.avatar.blob)

      erase(request)

      expect(ann.reload.avatar).not_to be_attached
      expect(lesson.reload.audio.download).to eq('Ann face')
    end

    it 'works in bounded batches and counts every row once' do
      erase(request, batch_size: 2)

      receipts = ErasureReceipt.where(ref: 'r-1')
      expect(receipts.where(event: 'erase', table_name: 'events').pluck(:row_count)).to eq([2, 2, 2])
      expect(receipts.find_by(event: 'locked').counts).to include('events' => 6, 'courses' => 2, 'payments' => 1)
      expect(receipts.find_by(event: 'erased').counts).to eq(
        'active_storage_attachments' => 1, 'events' => 6, 'courses' => 2, 'comments' => 1, 'learners' => 1
      )
    end
  end

  describe 'the waiting period' do
    it 'changes nothing before the date' do
      pending = request(not_before: 1.day.from_now)

      expect(erase(pending)).to eq('waiting')
      expect(ann.reload.name).to eq('Ann')
      expect(events).to eq(%w[requested])
    end

    it 'does not erase while a hold is placed, and does after its release' do
      held = request
      held.hold!('legal_claim')

      expect(erase(held)).to eq('waiting')
      expect(ann.reload.name).to eq('Ann')

      held.release!
      expect(erase(held)).to eq('erased')
      expect(events).to start_with(%w[requested held released locked])
    end

    it 'can be cancelled, after which nothing is erased' do
      cancelled = request
      cancelled.cancel!

      expect(erase(cancelled)).to eq('cancelled')
      expect(ann.reload.name).to eq('Ann')
    end

    it 'refuses a hold or a cancellation after the point of no return' do
      done = request
      erase(done)

      expect { done.hold!('legal_claim') }.to raise_error(ErasureEngine::Refused)
      expect { done.cancel! }.to raise_error(ErasureEngine::Refused)
      expect(done.reload.state).to eq('erased')
    end
  end

  describe 'repeating and resuming' do
    it 'returns the same request for the same ref and refuses the ref for another person' do
      first = request

      expect(request).to eq(first)
      expect { request(bob) }.to raise_error(ErasureEngine::Refused)
      expect(events).to eq(%w[requested])
    end

    it 'says so when the person is not known here' do
      expect { described_class.request!(ref: 'r-9', subject_id: 404, not_before: due, manifest: manifest) }
        .to raise_error(ErasureEngine::UnknownSubject)
      expect(ErasureRequest.count).to eq(0)
    end

    it 'does nothing the second time' do
      done = request
      erase(done)

      expect { erase(done) }.not_to change(ErasureReceipt, :count)
    end

    it 'finishes after an interruption, with one final receipt and no personal data in the record' do
      refuse_to_delete_courses
      interrupted = request

      expect { erase(interrupted) }.to raise_error(ErasureEngine::StepFailed) { |error|
        expect(error.message).to eq('step 3 (erase courses): statement_invalid')
        expect(error.cause).to be_nil
      }
      expect(interrupted.reload.state).to eq('locked')
      expect(Event.count).to eq(0)
      expect(ann.reload.name).to eq('Ann')
      expect { request.cancel! }.to raise_error(ErasureEngine::Refused)

      db.execute('DROP TRIGGER refuse ON courses; DROP FUNCTION refuse()')
      expect(erase(interrupted)).to eq('erased')

      expect(events.count('erased')).to eq(1)
      expect(events.count('locked')).to eq(1)
      expect(ErasureReceipt.find_by(event: 'failed')).to have_attributes(step: 3, table_name: 'courses', reason: 'statement_invalid')
      recorded = (Fixtures.rows('erasure_receipts') + Fixtures.rows('erasure_requests')).to_json
      expect(recorded).not_to match(/ann|example\.com/i)
    ensure
      db.execute('DROP TRIGGER IF EXISTS refuse ON courses; DROP FUNCTION IF EXISTS refuse()')
    end

    it 'does not report erased while a value that should be gone is still there' do
      random = Fixtures.manifest { scrub 'learners', where: 't.id = :id', set: { locale: sql('random()::text') } }

      expect { erase(request, manifest: random) }.to raise_error(ErasureEngine::StepFailed, 'check: residual_rows')
      expect(ErasureRequest.find_by(ref: 'r-1').state).to eq('locked')
      expect(ErasureReceipt.find_by(event: 'failed').counts).to eq('learners' => 1)
    end
  end

  describe 'receipts' do
    it 'cannot be changed or removed' do
      request
      receipt = ErasureReceipt.last

      expect { receipt.update!(row_count: 5) }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { db.execute('UPDATE erasure_receipts SET row_count = 5') }.to raise_error(ActiveRecord::StatementInvalid, /permanent/)
      expect { db.execute('DELETE FROM erasure_receipts') }.to raise_error(ActiveRecord::StatementInvalid, /permanent/)
      expect(ErasureReceipt.pluck(:row_count)).to eq([0])
    end

    it 'take no free text' do
      expect { ErasureReceipt.create!(ref: 'r', event: 'failed', reason: 'ann@example.com bounced') }
        .to raise_error(ActiveRecord::StatementInvalid, /erasure_receipts_reason/)
      expect { ErasureReceipt.create!(ref: 'r', event: 'ann left') }
        .to raise_error(ActiveRecord::StatementInvalid, /erasure_receipts_event/)
    end

    it 'record which manifest the erasure ran under' do
      done = request
      erase(done)
      other = Fixtures.manifest { keep 'lessons', reason: 'customer_reporting' }

      expect(done.reload.manifest_sha256).to eq(manifest.sha256)
      expect(manifest.sha256).to match(/\A\h{64}\z/)
      expect(other.sha256).not_to eq(manifest.sha256)
    end
  end
end
