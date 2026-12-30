# erasure_engine

Erases one person's data from a Rails application's PostgreSQL database,
according to rules the application declares, and keeps a record that proves it
without containing what was erased.

It is the counterpart of
[archive_engine](https://github.com/reallyenglish-global/archive_engine), which
never deletes rows.

## What the application supplies

A manifest. Every table of the database appears in it exactly as the
application decided:

```ruby
# config/initializers/erasure_engine.rb
ErasureEngine.manifest do
  subject 'users'                                   # users.id names the person here

  files  'User', :avatar                            # Active Storage attachments
  erase  'answers', where: 't.enrollment_id IN (SELECT id FROM enrollments WHERE user_id = :id)'
  erase  'enrollments', where: 't.user_id = :id'
  scrub  'comments', where: 't.user_id = :id', set: { body: '' }
  scrub  'users', where: 't.id = :id', reviewed: %w[locale_name],
                  set: { name: nil, email: sql("'erased-' || t.id || '@erased.invalid'") }
  keep   'payments', where: 't.user_id = :id', reason: 'statutory', reviewed: %w[payer_name]
  shared 'lessons', 'courses'
  shared_files 'Lesson', :audio
end
```

- `where` and `sql(...)` are SQL written by the application, never input from
  a request. The row is `t`, the person's local id is `:id`.
- Steps run in the order written. Put rows that point at other rows first.
- `keep` needs a reason: `statutory`, `customer_reporting`, `legal_claim` or
  `security`.
- A replacement value must be the same every time it is computed. A random
  one never settles and the erasure fails its final check.

## What the engine guarantees

| Guarantee | How |
|---|---|
| No table escapes | `manifest.check!(connection)` raises when a table is not in the manifest, when a column named like personal data (`email`, `name`, `phone`, `ip`, `address`, `login`, `token`, `password`, `birth`) survives in a table without being scrubbed or listed as `reviewed`, and when stored files of an undeclared kind exist. Run it in CI. It also runs before every erasure |
| One person only | One bound id. A rule on the subject table that matches more than one row stops the erasure before it starts |
| Nothing before its time | Nothing changes until `not_before`, and not while a hold is placed. Both are read again under a row lock at the point of no return |
| Can be interrupted and repeated | One transaction per batch together with its receipt. Running again continues where it stopped |
| Erased means checked | The request becomes `erased` only when no rule finds anything left to do |
| The record holds no personal data | Receipts have a ref, a step, a table name, counts and codes from fixed lists, enforced by the database. Errors are reduced to a code: database messages quote row values |
| Receipts are permanent | A trigger refuses UPDATE and DELETE |

## Use

```ruby
request = ErasureEngine.request!(ref: 'request-8841', subject_id: user.id, not_before: 30.days.from_now)

request.hold!('legal_claim')   # until release!
request.cancel!                # only before the lock

ErasureEngine::Eraser.new(request).run   # => 'waiting', 'erased', ...
```

`request!` with a ref that exists returns the same request, and raises
`ErasureEngine::Refused` if it was for somebody else. `run` raises
`ErasureEngine::Invalid` when the manifest does not cover the database (nothing
has changed) and `ErasureEngine::StepFailed` when a step fails after the lock
(run it again once the cause is fixed).

States: `waiting` to `locked` to `erased`, or `waiting` to `cancelled`. After
`locked` nothing can be held, cancelled or brought back.

## Install

```ruby
gem 'erasure_engine', github: 'reallyenglish-global/erasure_engine', tag: 'v0.1.0'
```

```sh
bin/rails erasure_engine:install:migrations db:migrate
```

Requires Rails 8.1, PostgreSQL, and an `ApplicationRecord`.

## What it does not do

- Tell other applications. Coordination between applications is the next step
  and is not in this version.
- Hide the person or sign them out during the waiting period. That is the
  application's own soft delete.
- Destroy `archive_engine` archives of the person. Planned.
- Know which rows belong to a person. If a predicate is wrong, the wrong rows
  go. Each application needs a test that erases one person and compares
  everybody else's rows before and after.
- Erase backups, logs, search indexes or anything else outside the database
  and Active Storage.
- Fail when the number of rows erased differs from the number counted at the
  lock. Both are recorded.

## Development

```sh
bundle exec rspec     # needs a local PostgreSQL, creates erasure_engine_test
bundle exec rubocop
```

## License

MIT. See [LICENSE](LICENSE).
