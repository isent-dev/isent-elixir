import Config

# The Swoosh adapter sends through Req, so Swoosh needs no HTTP client of its own.
config :swoosh, :api_client, false
