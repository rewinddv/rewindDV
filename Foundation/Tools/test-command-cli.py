#!/usr/bin/env python3
"""Build both CLI modes and check local inventory/rejection without a socket."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
env = os.environ.copy()
identity = json.loads((root / 'Foundation/Config/ProductIdentity.json').read_text())
version = identity['product_version']
label = identity['channel'].capitalize()
app_build = identity['app_build']
driver_build = identity['driver_build']
with tempfile.TemporaryDirectory(prefix='rewinddv-cli-regression-') as tmp:
    catalog = {}
    for name, flag, expected in [('full', [], 78), ('offline', ['-D', 'REWINDDV_OFFLINE_DISTRIBUTION'], 64)]:
        exe = str(Path(tmp) / name)
        subprocess.run(['xcrun','swiftc','-parse-as-library','-O',*flag,
                        str(root/'Foundation/Tools/RewindDVCommandCLI/main.swift'),str(root/'Foundation/Sources/RewindDVMonitorCore/ProductIdentity.swift'),'-o',exe], env=env,check=True)
        assert subprocess.check_output([exe, '--version'], text=True).strip() == f"rewindDV {version} ({label}) · App {app_build} · Driver {driver_build}"
        identity_response = subprocess.run([exe, 'mcp'], input=json.dumps({'jsonrpc':'2.0','id':0,'method':'initialize'})+'\n', text=True, capture_output=True, check=True)
        assert json.loads(identity_response.stdout)['result']['serverInfo']['version'] == version
        response = subprocess.run([exe,'mcp'], input=json.dumps({'jsonrpc':'2.0','id':1,'method':'tools/list'})+'\n',
                                  text=True,capture_output=True,check=True)
        tools = json.loads(response.stdout)['result']['tools']
        assert len(tools) == expected and len({t['name'] for t in tools}) == expected
        catalog[name] = {t['name'] for t in tools}
    excluded = catalog['full'] - catalog['offline']
    assert {name for name in excluded if name.startswith("rewinddv_slow_")} == {
        "rewinddv_slow_" + name for name in ("inquire","characterize","status","stop","cancel")}
    assert "rewinddv_slow_profile" in catalog["offline"]
    assert all("rewinddv_speed_" + name in catalog["offline"] for name in ("compare","status","choose","summary","export","cancel"))
    assert len(excluded) == 14 and catalog['offline'] < catalog['full']
    for name in sorted(excluded):
        response = subprocess.run([str(Path(tmp)/'offline'),'mcp'], input=json.dumps({
            'jsonrpc':'2.0','id':2,'method':'tools/call','params':{'name':name,'arguments':{}}})+'\n',
            text=True,capture_output=True,check=True)
        assert json.loads(response.stdout)['error']['code'] == -32602
    print('PASS: normal78/offline64 inventories; all 14 hardware calls reject locally; no socket or hardware calls')
