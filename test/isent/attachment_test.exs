defmodule Isent.AttachmentTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  alias Isent.Attachment

  @moduletag :tmp_dir

  defmodule PoisonStatusAdapter do
    @moduledoc false
    def run(request), do: {request, %Req.Response{status: "500 ?sig=secret_sig"}}
  end

  test "from_binary/3 encodes base64 and guesses the content type" do
    assert %Attachment{filename: "usage.csv", content: "aWQsY291bnQKMSwyCg==", content_type: "text/csv"} =
             Attachment.from_binary("id,count\n1,2\n", "usage.csv")

    assert %{content_type: "application/octet-stream"} = Attachment.from_binary(<<0, 1>>, "blob")

    assert %{content_type: "application/x-custom"} =
             Attachment.from_binary("x", "a.pdf", content_type: "application/x-custom")
  end

  test "from_path/2 reads the file", %{tmp_dir: dir} do
    path = Path.join(dir, "invoice.pdf")
    File.write!(path, "%PDF-1.7")

    assert {:ok, %{filename: "invoice.pdf", content: content, content_type: "application/pdf"}} =
             Attachment.from_path(path)

    assert Base.decode64!(content) == "%PDF-1.7"
    assert %{filename: "renamed.pdf"} = Attachment.from_path!(path, filename: "renamed.pdf")
  end

  test "from_path/2 returns the reason when the file cannot be read", %{tmp_dir: dir} do
    missing = Path.join(dir, "missing.pdf")
    assert {:error, :enoent} = Attachment.from_path(missing)
    assert_raise File.Error, ~r/missing.pdf/, fn -> Attachment.from_path!(missing) end
  end

  test "attachments are sent in the email body" do
    respond(200, %{"id" => "em_1"})
    attachment = Attachment.from_binary("hello", "hello.txt")

    Isent.Emails.send(client(), %{
      from: "a@acme.com",
      to: "b@example.com",
      subject: "Hi",
      text: "x",
      attachments: [attachment]
    })

    assert %{"attachments" => [%{"filename" => "hello.txt", "content" => "aGVsbG8=", "content_type" => "text/plain"}]} =
             request!().body
  end

  test "sends bare inline IDs from binary and file helpers and omits absent IDs", %{tmp_dir: dir} do
    respond(200, %{id: "em_1"})
    path = Path.join(dir, "icon.png")
    File.write!(path, <<0, 255>>)
    logo = Attachment.from_binary("abc", "logo.png", content_id: "logo@acme.com")
    icon = Attachment.from_path!(path, content_id: "icon")
    plain = Attachment.from_binary("hi", "hello.txt")

    assert logo[:content_id] == "logo@acme.com"
    assert {"alt", ^plain} = pop_in(put_in(plain[:content_id], "alt")[:content_id])

    email = %{
      from: "a@acme.com",
      to: "b@example.com",
      subject: "Hi",
      html: ~s(<img src="cid:logo@acme.com"><img src="cid:icon">),
      attachments: [logo, icon, plain]
    }

    assert {:ok, %{id: "em_1"}} = Isent.Emails.send(client(), email)

    assert request!().body["attachments"] == [
             %{
               "filename" => "logo.png",
               "content_type" => "image/png",
               "content" => "YWJj",
               "content_id" => "logo@acme.com"
             },
             %{"filename" => "icon.png", "content_type" => "image/png", "content" => "AP8=", "content_id" => "icon"},
             %{"filename" => "hello.txt", "content_type" => "text/plain", "content" => "aGk="}
           ]

    assert_raise ArgumentError, ~r/attachments/, fn -> Isent.Emails.batch(client(), [email]) end
    assert requests() == []
  end

  test "sent attachment metadata keeps contentType and optional content_id" do
    respond(200, %{
      attachments: [
        %{filename: "logo.png", contentType: "image/png", content_id: "logo", size: 3},
        %{filename: "hello.txt", contentType: "text/plain", size: 2}
      ]
    })

    assert {:ok, %{attachments: [inline, plain]}} = Isent.Emails.get(client(), "em_1")
    assert inline == %{filename: "logo.png", contentType: "image/png", content_id: "logo", size: 3}
    assert plain == %{filename: "hello.txt", contentType: "text/plain", size: 2}
  end

  describe "from_url/2" do
    # A file server: answers by path, and tells the test each URL it was asked for.
    defp files(test \\ self()) do
      fn conn ->
        Kernel.send(test, {:fetched, "#{conn.scheme}://#{conn.host}#{conn.request_path}"})
        serve(conn.request_path, Plug.Conn.fetch_query_params(conn))
      end
    end

    defp serve("/invoices/2025%2012.pdf", conn) do
      conn |> Plug.Conn.put_resp_header("content-type", "application/pdf; name=x") |> Plug.Conn.send_resp(200, "%PDF")
    end

    defp serve(path, conn) when path in ["/plain", "/"], do: Plug.Conn.send_resp(conn, 200, "id,count")

    defp serve("/redirect", conn) do
      conn |> Plug.Conn.put_resp_header("location", conn.query_params["to"]) |> Plug.Conn.send_resp(302, "")
    end

    defp serve("/loop", conn),
      do: conn |> Plug.Conn.put_resp_header("location", "/loop") |> Plug.Conn.send_resp(301, "")

    defp serve("/big", conn) do
      conn |> Plug.Conn.put_resp_header("content-length", "#{3 * 1024 * 1024 + 1}") |> Plug.Conn.send_resp(200, "")
    end

    defp serve("/chunked-big", conn) do
      chunk = :binary.copy("a", 1024 * 1024)

      Enum.reduce(1..4, Plug.Conn.send_chunked(conn, 200), fn _, conn ->
        {:ok, conn} = Plug.Conn.chunk(conn, chunk)
        conn
      end)
    end

    defp serve("/exactly-3mb", conn), do: Plug.Conn.send_resp(conn, 200, :binary.copy("a", 3 * 1024 * 1024))
    defp serve("/slow", conn), do: Req.Test.transport_error(conn, :timeout)
    defp serve(_path, conn), do: Plug.Conn.send_resp(conn, 404, "")

    defp fetch(url, opts \\ []), do: Attachment.from_url(url, [req_options: [plug: files()]] ++ opts)

    test "downloads the file, named after the URL's last segment, typed by the response" do
      assert {:ok, %{filename: "2025 12.pdf", content: "JVBERg==", content_type: "application/pdf"}} =
               fetch("https://files.acme.com/invoices/2025%2012.pdf")

      assert {:ok, %{filename: "usage.csv", content_type: "text/csv"}} =
               fetch("https://files.acme.com/plain", filename: "usage.csv")

      assert {:ok, %{filename: "plain", content_type: "text/x-custom"}} =
               fetch("http://files.acme.com/plain", content_type: "text/x-custom")

      assert %{content: "aWQsY291bnQ="} =
               Attachment.from_url!("https://files.acme.com/plain", req_options: [plug: files()])
    end

    test "immediate and deferred URLs retain inline IDs, including string-keyed maps" do
      url = "https://files.acme.com/plain"
      assert {:ok, file} = fetch(url, content_id: "one")

      attachments = [
        file,
        Attachment.url!(url, content_id: "two"),
        %{url: url, content_id: "three"},
        %{"url" => url, "content_id" => "four"}
      ]

      assert {:ok, resolved} = Attachment.resolve(attachments, req_options: [plug: files()])
      assert Enum.map(resolved, & &1.content_id) == ["one", "two", "three", "four"]
      assert Enum.all?(resolved, &(&1.content == "aWQsY291bnQ="))
    end

    test "takes only absolute http and https URLs, before any request" do
      for url <- ["ftp://files.acme.com/a.pdf", "file:///etc/passwd", "/relative.pdf", "https://", "nope", 42] do
        assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} = fetch(url)
        assert message =~ "not an absolute http(s) URL"
      end

      refute_received {:fetched, _}
    end

    test "follows redirects to http and https, relative ones too; the name comes from the URL given" do
      assert {:ok, %{filename: "redirect", content: "aWQsY291bnQ="}} =
               fetch("http://files.acme.com/redirect?to=https://cdn.acme.com/plain")

      assert_received {:fetched, "http://files.acme.com/redirect"}
      assert_received {:fetched, "https://cdn.acme.com/plain"}

      assert {:ok, %{content: "aWQsY291bnQ="}} = fetch("https://files.acme.com/redirect?to=/plain")
    end

    test "refuses a redirect to another scheme or from https to http, before following it" do
      for {from, to} <- [
            {"https", "http://files.acme.com/plain"},
            {"http", "ftp://files.acme.com/plain"},
            {"https", "file:///etc/passwd"}
          ] do
        assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} =
                 fetch("#{from}://files.acme.com/redirect?to=#{URI.encode_www_form(to)}")

        assert message =~ "which is not followed"
      end

      refute_received {:fetched, "http://files.acme.com/plain"}
      refute_received {:fetched, "ftp://" <> _}
    end

    test "follows at most 10 redirects" do
      assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} = fetch("https://files.acme.com/loop")
      assert message =~ "more than 10 redirects"

      fetched = for _ <- 1..11, do: assert_received({:fetched, "https://files.acme.com/loop"})
      assert length(fetched) == 11
      refute_received {:fetched, _}
    end

    test "stops past 3 MB, declared or read, with invalid_attachment" do
      for path <- ["/big", "/chunked-big"] do
        assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} =
                 fetch("https://files.acme.com#{path}")

        assert message =~ "larger than 3 MB"
      end

      assert {:ok, %{filename: "exactly-3mb"}} = fetch("https://files.acme.com/exactly-3mb")
    end

    test "an answer other than 2xx is invalid_attachment, a timeout is timeout" do
      assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} =
               fetch("https://files.acme.com/missing")

      assert message =~ "HTTP 404"

      assert {:error, %Isent.Error{name: :timeout}} = fetch("https://files.acme.com/slow", receive_timeout: 5)

      assert_raise Isent.Error, ~r/invalid_attachment/, fn ->
        Attachment.from_url!("https://files.acme.com/missing", req_options: [plug: files()])
      end
    end

    test "needs a filename when the URL has no last segment" do
      assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} = fetch("https://files.acme.com/")
      assert message =~ "needs a filename"
      assert {:ok, %{filename: "index.csv"}} = fetch("https://files.acme.com/", filename: "index.csv")
    end

    test "redacts signed query, userinfo, path, and fragment from download errors" do
      signed = "https://user:pass@files.acme.com/dl/tok_path_secret/missing?X-Amz-Signature=secret_sig#frag"
      assert {:error, %Isent.Error{name: :invalid_attachment, message: message}} = fetch(signed)
      assert message =~ "https://files.acme.com"
      refute message =~ "tok_path_secret"
      refute message =~ "/missing"
      refute message =~ "secret_sig"
      refute message =~ "user:pass"
      refute message =~ "#frag"

      for bad <- ["ftp://user:pass@files.acme.com/a.pdf?sig=secret_sig", "http://user:pass@[::1?sig=secret_sig"] do
        assert {:error, %Isent.Error{name: :invalid_attachment, message: bad_msg}} = fetch(bad)
        refute bad_msg =~ "user:pass"
        refute bad_msg =~ "secret_sig"
      end
    end
  end

  test "an attachment given as a URL is downloaded when the email is sent" do
    test = self()
    files = files(test)

    Req.Test.stub(Isent.Stub, fn conn ->
      if conn.host == "api.isent.test" do
        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        Kernel.send(test, {:sent, Jason.decode!(raw)})
        conn |> Plug.Conn.put_resp_content_type("application/json") |> Plug.Conn.send_resp(200, ~s({"id":"em_1"}))
      else
        files.(conn)
      end
    end)

    email = %{from: "a@acme.com", to: "b@example.com", subject: "Hi", text: "x"}

    assert {:ok, %{id: "em_1"}} =
             Isent.Emails.send(
               client(),
               Map.put(email, :attachments, [
                 %{url: "https://files.acme.com/invoices/2025%2012.pdf"},
                 %{"url" => "https://files.acme.com/plain", "filename" => "usage.csv"},
                 Attachment.from_binary("hello", "hello.txt")
               ])
             )

    assert_received {:sent, %{"attachments" => attachments}}

    assert attachments == [
             %{"filename" => "2025 12.pdf", "content" => "JVBERg==", "content_type" => "application/pdf"},
             %{"filename" => "usage.csv", "content" => "aWQsY291bnQ=", "content_type" => "text/csv"},
             %{"filename" => "hello.txt", "content" => "aGVsbG8=", "content_type" => "text/plain"}
           ]

    # A failed download fails the send: nothing is sent.
    assert {:error, %Isent.Error{name: :invalid_attachment}} =
             Isent.Emails.send(client(), Map.put(email, :attachments, [%{url: "https://files.acme.com/missing"}]))

    refute_received {:sent, _}

    for bad <- ["ftp://user:pass@files.acme.com/a.pdf?sig=secret_sig", "http://user:pass@[::1?sig=secret_sig"] do
      assert {:error, %Isent.Error{name: :invalid_attachment, message: msg}} = Attachment.from_url(bad)
      assert msg =~ "<invalid-url>"
      refute msg =~ "files.acme.com"
      refute msg =~ "user:pass"
      refute msg =~ "secret_sig"
    end

    assert {:error, %Isent.Error{name: :invalid_attachment, message: poison_msg}} =
             Attachment.from_url("https://files.acme.com/dl/tok_path_secret/a.pdf?sig=secret_sig",
               req_options: [adapter: PoisonStatusAdapter]
             )

    assert poison_msg == "Could not fetch the attachment https://files.acme.com."

    final_tok_url = "https://user:pass@files.acme.com/dl/tok_final_segment?X-Amz-Signature=secret_sig#frag"
    deferred = Attachment.url!(final_tok_url)
    deferred_dbg = inspect(deferred)
    assert deferred_dbg =~ "https://files.acme.com"
    refute deferred_dbg =~ "tok_final_segment"
    refute deferred_dbg =~ "secret_sig"
    refute deferred_dbg =~ "user:pass"
    refute deferred_dbg =~ "#frag"

    ok_plug = fn conn ->
      conn |> Plug.Conn.put_resp_header("content-type", "application/pdf") |> Plug.Conn.send_resp(200, "secret_pdf")
    end

    downloaded_att = Attachment.from_url!(final_tok_url, req_options: [plug: ok_plug])
    assert downloaded_att.filename == "tok_final_segment"
    dl_dbg = inspect(downloaded_att)
    assert dl_dbg =~ "[from-url]"
    assert dl_dbg =~ "base64 chars>"
    refute dl_dbg =~ "tok_final_segment"
    refute dl_dbg =~ "secret_sig"
    refute dl_dbg =~ "secret_pdf"
    refute dl_dbg =~ downloaded_att.content
  end
end
