# The default client (no client argument) talks to the Req.Test stub of the calling test process.
Application.put_env(:isent, :api_key, "is_test_default")
Application.put_env(:isent, :base_url, "https://api.isent.test/v1")
Application.put_env(:isent, :req_options, plug: {Req.Test, Isent.Stub})

ExUnit.start(exclude: [:contract])
