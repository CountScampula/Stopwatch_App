#!/bin/bash
# Packt die portable Version (web/) als Stoppuhr-portabel.zip
set -euo pipefail
cd "$(dirname "$0")/.."
rm -f Stoppuhr-portabel.zip
(cd web && zip -q -X ../Stoppuhr-portabel.zip "Stoppuhr.html" "Stoppuhr starten.cmd" "LIESMICH.txt")
echo "Stoppuhr-portabel.zip erstellt"
