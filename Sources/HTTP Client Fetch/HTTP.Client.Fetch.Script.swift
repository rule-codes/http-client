public import HTTP_Client

extension HTTP.Client.Fetch {
    public enum Script {}
}

extension HTTP.Client.Fetch.Script {
    public static let source: Swift.String = #"""
        export const http_client_fetch = ({ memory, exports }) => {
          const answers = new Map();
          const decoder = new TextDecoder();
          const encoder = new TextEncoder();

          const answer = async (id, frame) => {
            const end = frame.findIndex((byte, at) => byte === 10 && frame[at + 1] === 10);
            const [method, target, ...fields] = decoder.decode(frame.subarray(0, end)).split("\n");
            const headers = fields.map((field) => { const at = field.indexOf(":"); return [field.slice(0, at), field.slice(at + 1).trim()]; });
            const body = method === "GET" || method === "HEAD" ? undefined : frame.subarray(end + 2);
            const response = await fetch(target, { method, headers, body });
            let head = response.status + "\n";
            response.headers.forEach((value, name) => { head += name + ": " + value + "\n"; });
            const start = encoder.encode(head + "\n");
            const content = new Uint8Array(await response.arrayBuffer());
            const bytes = new Uint8Array(start.length + content.length);
            bytes.set(start);
            bytes.set(content, start.length);
            return bytes;
          };

          return {
            http_client_fetch: {
              send(id, pointer, count) {
                const frame = new Uint8Array(memory().buffer, pointer, count).slice();
                answer(id, frame).then(
                  (bytes) => { answers.set(id, bytes); exports().http_client_fetch_complete(id, bytes.length); },
                  () => exports().http_client_fetch_complete(id, -1),
                );
              },
              take(id, pointer, capacity) {
                const bytes = answers.get(id);
                answers.delete(id);
                new Uint8Array(memory().buffer, pointer, capacity).set(bytes.subarray(0, capacity));
                return bytes.length;
              },
            },
          };
        };
        """#
}
