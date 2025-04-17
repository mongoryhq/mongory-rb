# Mongory-rb

A Mongo-like in-memory query DSL for Ruby.

Mongory lets you filter and query in-memory collections using syntax and semantics similar to MongoDB. It is designed for expressive chaining, symbolic operators, and composable matchers.

## Installation
### Rails Generator

You can install a starter configuration with:

```bash
rails g mongory:install
```

This will generate `config/initializers/mongory.rb` and set up:
- Optional symbol operator snippets (e.g. `:age.gt => 18`)
- Class registration (e.g. `Array`, `ActiveRecord::Relation`, etc.)
- Custom value/key converters for your ORM

Add to your Gemfile:

```bash
bundle add mongory-rb
```

Or install manually:

```bash
gem install mongory-rb
```

## Basic Usage

```ruby
records = [
  { 'name' => 'Jack', 'age' => 18, 'gender' => 'M' },
  { 'name' => 'Jill', 'age' => 15, 'gender' => 'F' },
  { 'name' => 'Bob',  'age' => 21, 'gender' => 'M' },
  { 'name' => 'Mary', 'age' => 18, 'gender' => 'F' }
]

result = records.mongory
  .where(:age.gte => 18)
  .or({ :name => /J/ }, { :name.eq => 'Bob' })
  .limit(2)
  .to_a

puts result
```

This adds an `$or` condition across multiple subqueries.

## 📚 Documentation

Mongory is modular and extensible. Explore the following sections for advanced usage:

- [Supported Operators](docs/operators.md)
- [Custom Matchers](docs/custom_matchers.md)
- [Query API Reference](docs/query_api.md)
- [Configuration](docs/configuration.md)
- [Debugging Tools](docs/debugging.md)
- [Architecture Overview](docs/architecture.md)

## Development

- After cloning the repo, install dependencies:

  ```bash
  bundle install
  ```

- Run tests with RSpec:

  ```bash
  bundle exec rspec
  ```

- To generate YARD documentation:

  ```bash
  yard doc
  ```

- For an interactive console, run:

  ```bash
  bin/console
  ```

## Contributing

Contributions are welcome! Here's how you can help:

1. **Fork the repository**.
2. **Create a new branch** for each significant change.
3. **Write tests** for your changes.
4. **Send a pull request**.

Please ensure your code adheres to the project's style guide and that all tests pass before submitting.

## Code of Conduct

Everyone interacting in the Mongory-rb project's codebases, issue trackers, chat rooms, and mailing lists is expected to follow the [code of conduct](https://github.com/koten0224/mongory-rb/blob/main/CODE_OF_CONDUCT.md).

## License

MIT. See LICENSE file.
