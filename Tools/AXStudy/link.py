# SPDX-License-Identifier: Apache-2.0
import json,subprocess
from pathlib import Path
p=Path('dd/Build/Products/Release')
l=json.load(open('idb/LibraryPackage.json'))['libraries']['FBSimulatorAX']
a=['xcrun','swiftc','-target','arm64-apple-macosx15.0','-parse-as-library','-O','-I',str(p),'-I','idb/PrivateHeaders','-I','idb/FBControlCoreObjC/include',str(Path(__file__).with_name('Read.swift')),'-o','read-ax']
a.extend(str(p/lib) for lib in l['archives'])
for f in l['frameworks']: a+=['-framework',f.split('.')[0]]
for f in l['linker_flags']: a+=['-Xlinker',f if f.startswith('-') else 'idb/'+f]
subprocess.run(a,check=True)
