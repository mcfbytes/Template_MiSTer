#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# tb/de25/tools.sh's ip-deploy: writes the parameters it is given in an .ip's form, and the message lines of ipgen.txt
for a in "$@"; do
	case $a in --output-name=*) name=${a#*=};; --output-directory=*) dir=${a#*=};; esac
done
for a in "$@"; do
	case $a in --component-parameter=*) a=${a#*=}
		echo "<ipxact:parameter parameterId=\"${a%%=*}\">"; echo "<ipxact:value>${a#*=}</ipxact:value>";; esac
done > "$dir/$name.ip"
[ ! -f ipgen.txt ] || grep "$name\." ipgen.txt || :
