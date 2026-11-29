{
  self,
  pkgs,
  lib,
  ...
}:
let
  source = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../lib/schema-contracts.ncl
      (lib.fileset.fileFilter (file: file.name == "schema.ncl" || file.name == "schemas.ncl") ../modules)
      ../inventory/core/contracts.ncl
      ../inventory/core/machines.ncl
      ../inventory/services/contracts.ncl
      ../inventory/services/settings-contracts.ncl
    ];
  };
  wasmSchemas = pkgs.writeText "wasm-module-schemas.json" (builtins.toJSON self.lib.moduleSchemas);
  mkSettings = import ../lib/mk-settings.nix { inherit lib; };
  nullableInteger =
    (mkSettings.mkInterface self.lib.moduleSchemas.kiln-implementer.default)
    .options.selectedCampaignDataGid.type;
in
{
  checks.nickel-schema-contracts =
    assert lib.assertMsg (
      nullableInteger.check null
      && nullableInteger.check 42
      && !nullableInteger.check 1.5
      && !nullableInteger.check "42"
    ) "The existing nullable integer schema must resolve to a null-or-integer Nix option";
    pkgs.runCommand "nickel-schema-contracts"
      {
        nativeBuildInputs = [
          pkgs.nickel
          pkgs.python3
        ];
      }
      ''
        nickel typecheck ${source}/lib/schema-contracts.ncl
        python - ${source} ${wasmSchemas} <<'PY'
        import json
        import subprocess
        import sys
        from pathlib import Path

        source = Path(sys.argv[1])
        schema_import = 'import ' + json.dumps(str(source / 'lib/schema-contracts.ncl'))
        settings_import = 'import ' + json.dumps(str(source / 'inventory/services/settings-contracts.ncl'))
        services_import = 'import ' + json.dumps(str(source / 'inventory/services/contracts.ncl'))

        def term(value):
            return "(std.deserialize 'Json " + json.dumps(json.dumps(value)) + ")"

        def export(expression, *, rejects=False):
            result = subprocess.run(
                ['nickel', 'export', '--format', 'json'], input=expression,
                text=True, capture_output=True,
            )
            if rejects:
                assert result.returncode != 0, result.stdout
                return
            assert result.returncode == 0, result.stderr
            return json.loads(result.stdout)

        native = export('import ' + json.dumps(str(source / 'modules/schemas.ncl')))
        assert native == json.loads(Path(sys.argv[2]).read_text())

        valid = [
            ({'type': 'bool', 'default': False}, False),
            ({'type': 'string', 'default': 'value'}, 'value'),
            ({'type': 'number', 'default': -2}, -2),
            ({'type': 'port', 'default': 65535}, 1),
            ({'type': 'array', 'default': [1, 'two']}, [False]),
            ({'type': 'array_string', 'default': ['one']}, ['two']),
            ({'type': 'record', 'default': {'nested': True}}, {'nested': False}),
            ({'type': 'nullable_string', 'default': None}, None),
            ({'type': 'nullable_number', 'default': None}, None),
            ({'type': 'nullable_number', 'default': 42}, 7),
            ({'type': 'nullable_record', 'default': None}, {'nested': True}),
            ({'type': 'enum', 'values': ['cpu', 'gpu'], 'default': 'cpu'}, 'gpu'),
        ]
        for descriptor, value in valid:
            expression = 'let sc = ' + schema_import + ' in let entries = sc.mk_validator ' + term({'field': descriptor}) + ' in (std.array.first entries).check (' + term(value) + ')'
            assert export(expression) is True

        invalid = [
            {'type': 'not-a-real-type'},
            {'type': 'bool', 'default': 'not-a-bool'},
            {'type': 'bool', 'defualt': False},
            {'type': 'bool', 'description': 42},
            {'type': 'number', 'default': 1.5},
            {'type': 'nullable_number', 'default': 1.5},
            {'type': 'port', 'default': 1.5},
            {'type': 'port', 'default': 65536},
            {'type': 'string', 'values': ['not-an-enum']},
            {'type': 'enum'},
            {'type': 'enum', 'values': []},
            {'type': 'enum', 'values': ['cpu'], 'default': 'gpu'},
            {'type': 'enum', 'values': [1]},
        ]
        for descriptor in invalid:
            for contract, value in (
                ('FieldDescriptor', descriptor),
                ('RoleSchema', {'field': descriptor}),
                ('Schema', {'server': {'field': descriptor}}),
            ):
                export('let sc = ' + schema_import + ' in ' + term(value) + ' | sc.' + contract, rejects=True)
            # Descriptions are Nix-facing metadata, not consumed by the predicate.
            if 'description' not in descriptor:
                expression = 'let sc = ' + schema_import + ' in let entries = sc.mk_validator ' + term({'field': descriptor}) + ' in (std.array.first entries).label'
                export(expression, rejects=True)

        for value in ('not-a-schema', {'server': 42}):
            export('let sc = ' + schema_import + ' in ' + term(value) + ' | sc.Schema', rejects=True)

        errors = export('let settings = ' + settings_import + ' in settings.validate_fields "upmpdcli:server" "fixture" ' + term({'mpdPort': 1.5, 'upnpPort': 2.5}))
        assert any('.mpdPort:' in error for error in errors)
        assert any('.upnpPort:' in error for error in errors)
        required = export('let sc = ' + schema_import + ' in sc.mk_validator ' + term({'required': {'type': 'string'}, 'optional': {'type': 'bool', 'default': False}}) + ' |> std.array.map (fun entry => { name = entry.name, required = entry.required })')
        assert {entry['name']: entry['required'] for entry in required} == {'required': True, 'optional': False}

        for role in ({'settings': 42}, {'tags': {'all': False}}, {'machines': {'aspen3': {'settings': []}}}):
            value = {'instances': {'fixture': {'module': {'name': 'upmpdcli'}, 'roles': {'server': role}}}}
            export('let contracts = ' + services_import + ' in ' + term(value) + ' | contracts.Services', rejects=True)
        print('Schema descriptors, nested contracts, integer settings and native/WASM parity passed')
        PY
        touch "$out"
      '';
}
