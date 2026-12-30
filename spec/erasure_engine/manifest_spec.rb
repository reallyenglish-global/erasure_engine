# frozen_string_literal: true

RSpec.describe ErasureEngine::Manifest do
  let(:db) { ApplicationRecord.connection }

  def define(&) = described_class.define(&)

  it 'accepts a manifest that accounts for every table' do
    expect { Fixtures.manifest.check!(db) }.not_to raise_error
  end

  it 'refuses a database with a table the manifest does not mention' do
    db.create_table(:diaries) { |t| t.bigint :learner_id }

    expect { Fixtures.manifest.check!(db) }.to raise_error(ErasureEngine::Invalid, 'undeclared tables: diaries')
  ensure
    db.drop_table(:diaries)
  end

  it 'refuses a table or a column that does not exist' do
    expect { Fixtures.manifest { shared 'ghosts' }.check!(db) }.to raise_error(ErasureEngine::Invalid, 'unknown tables: ghosts')
    expect { Fixtures.manifest { scrub 'lessons', where: 'TRUE', set: { nickname: nil } }.check!(db) }
      .to raise_error(ErasureEngine::Invalid, 'unknown columns: lessons.nickname')
  end

  it 'refuses a personal looking column that is kept without having been reviewed' do
    db.add_column(:lessons, :author_email, :string)
    db.add_column(:learners, :last_sign_in_ip, :string)

    expect { Fixtures.manifest.check!(db) }
      .to raise_error(ErasureEngine::Invalid, 'unreviewed columns: learners.last_sign_in_ip, lessons.author_email')
  ensure
    db.remove_column(:lessons, :author_email)
    db.remove_column(:learners, :last_sign_in_ip)
  end

  it 'refuses stored files of a kind the manifest does not mention' do
    Course.class_eval { has_one_attached :certificate }
    Course.create!(learner_id: 1).certificate.attach(io: StringIO.new('pdf'), filename: 'c.pdf')

    expect { Fixtures.manifest.check!(db) }.to raise_error(ErasureEngine::Invalid, 'undeclared files: Course.certificate')
  end

  it 'refuses to start an erasure whose rule matches more than one row of the subject table' do
    wide = Fixtures.manifest { scrub 'learners', where: 't.locale = (SELECT locale FROM learners WHERE id = :id)', set: { phone: nil } }
    ann = Fixtures.learner('Ann')
    Fixtures.learner('Bob')
    request = ErasureEngine.request!(ref: 'r-1', subject_id: ann.id, not_before: 1.day.ago, manifest: wide)

    expect { ErasureEngine::Eraser.new(request, manifest: wide).run }
      .to raise_error(ErasureEngine::Invalid, 'a rule on learners matches 2 rows for one person')
    expect(request.reload.state).to eq('waiting')
    expect(Learner.pluck(:phone)).to eq(%w[0100 0100])
  end

  it 'refuses a rule that is not fully stated' do
    expect { define { erase 'events' } }.to raise_error(ArgumentError)
    expect { define { keep 'payments', reason: 'because' } }.to raise_error(ErasureEngine::Invalid, /reason/)
    expect { define { erase 'Events; DROP', where: 'TRUE' } }.to raise_error(ErasureEngine::Invalid, /name/)
    expect { define { shared 'lessons' }.check!(db) }.to raise_error(ErasureEngine::Invalid, 'no subject table')
  end
end
