# webgooh-stacks

Compose definitions of third-party ready-made stacks that run on one shared server under `/opt/<stack>`, managed as code.

## Usage

Each stack is a folder under `stacks/`: `docker-compose.yml`, a `.env.example` listing the keys of the host-only `.env`, and optional helper files. Run the gate locally before opening a pull request:

```
scripts/check.sh
scripts/test/policy.test.sh
```

## License

[MIT](LICENSE)
