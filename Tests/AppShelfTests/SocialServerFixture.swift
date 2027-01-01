import XCTest

/// A real child process, with one recorded JSONL conversation per invocation. No Codex login is used.
enum SocialServerFixture {
    struct Turn: Decodable {
        let mode: String
        let model: String
        let effort: String
        let prompt: String
        let images: [String]
        let outputKeys: [String]
    }

    static func turns(_ binary: URL) throws -> [Turn] {
        let log = binary.appendingPathExtension("turns")
        guard FileManager.default.fileExists(atPath: log.path) else { return [] }
        return try Data(contentsOf: log).split(separator: 10).map { try JSONDecoder().decode(Turn.self, from: $0) }
    }

    static func install(
        in folder: URL, writing: String = "", firstDraft: String? = nil,
        source: (url: String, evidence: String, pattern: String)? = nil,
        settings: [String: Any] = [:], startupError: String? = nil, hang: Bool = false, rerouted: Bool = false
    ) throws -> URL {
        let binary = folder.appending(path: "fake-codex")
        var config: [String: Any] = [
            "writing": writing, "settings": settings, "hang": hang, "rerouted": rerouted,
        ]
        config["firstDraft"] = firstDraft
        config["startupError"] = startupError
        if let source {
            config["source"] = [
                "platform": "youtube", "url": source.url, "evidence": source.evidence, "pattern": source.pattern,
            ]
        }
        try JSONSerialization.data(withJSONObject: config).write(to: binary.appendingPathExtension("config"))
        let script = #"""
            #!/usr/bin/python3
            import json, os, sys, time
            base = sys.argv[0]
            with open(base + '.config') as f:
                fixture = json.load(f)

            def read(method, ident=None):
                row = json.loads(input())
                with open(base + '.requests', 'a') as f:
                    print(json.dumps(row, ensure_ascii=False), file=f)
                assert row['method'] == method and row.get('id') == ident
                return row.get('params', {})

            def reply(ident, result):
                print(json.dumps({'id': ident, 'result': result}), flush=True)

            def notify(method, **params):
                params['threadId'] = 'fixture'
                print(json.dumps({'method': method, 'params': params}), flush=True)

            assert sys.argv[1:3] == ['app-server', '--stdio']
            assert os.path.basename(os.getcwd()).startswith('AppShelf-copy-')
            read('initialize', 1)
            if 'startupError' in fixture:
                print(fixture['startupError'], file=sys.stderr, flush=True)
                sys.exit(1)
            if fixture['hang']:
                time.sleep(8)
            reply(1, {'userAgent': 'test-server'})
            read('initialized')
            thread = read('thread/start', 2)
            assert os.path.samefile(thread['cwd'], os.getcwd())
            assert not any(name.endswith('.jpg') for name in os.listdir('.'))
            assert thread['model'] == 'gpt-6.3-astra'
            assert thread['config']['model_reasoning_effort'] == 'ultra'
            assert thread['ephemeral'] is True and thread['approvalPolicy'] == 'never'
            assert thread['sandbox'] == 'read-only'
            mode = thread['config']['web_search']
            assert mode in ('disabled', 'live')
            result = {
                'thread': {'id': 'fixture', 'ephemeral': True}, 'model': thread['model'],
                'reasoningEffort': 'ultra', 'approvalPolicy': 'never',
                'sandbox': {'type': 'readOnly', 'networkAccess': False}
            }
            for key, value in fixture['settings'].items():
                if value is None:
                    result.pop(key)
                else:
                    result[key] = value
            reply(2, result)
            turn = read('turn/start', 3)
            assert turn['threadId'] == 'fixture' and turn['model'] == thread['model']
            assert turn['effort'] == 'ultra' and turn['outputSchema']['properties']
            prompt, *pictures = turn['input']
            assert prompt['type'] == 'text' and all(p['type'] == 'localImage' for p in pictures)
            images = [p['path'] for p in pictures]
            assert all(os.path.getsize(path) > 0 for path in images)
            assert mode != 'live' or not images
            record = dict(mode=mode, model=turn['model'], effort=turn['effort'], prompt=prompt['text'],
                          images=images, outputKeys=list(turn['outputSchema']['properties']))
            with open(base + '.turns', 'a') as f:
                print(json.dumps(record), file=f)

            reply(3, {'turn': {'id': 't'}})
            if fixture['rerouted']:
                notify('model/rerouted', turnId='t')
            if mode == 'live':
                source = fixture.get('source')
                if source:
                    notify('item/completed', turnId='t', item={
                        'type': 'webSearch', 'action': {'type': 'openPage', 'url': source['url']}})
                text = json.dumps({'posts': [source] if source else []}, ensure_ascii=False)
            elif 'firstDraft' in fixture and '重新撰写' not in prompt['text']:
                text = fixture['firstDraft']
            else:
                text = fixture['writing']
            notify('item/completed', turnId='t', item={'type': 'agentMessage', 'phase': 'final_answer', 'text': text})
            notify('turn/completed', turn={'id': 't', 'status': 'completed'})
            """#
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return binary
    }
}
