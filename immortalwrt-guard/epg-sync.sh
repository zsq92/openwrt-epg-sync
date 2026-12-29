#!/bin/sh
# epg-sync -- manual one-shot EPG refresh via rtp2httpd-epg-guard
# Runs the full pipeline (download -> trim -> quality gate -> rollback if broken
# -> sync to GitHub), ignoring the coverage-based skip logic.
echo "==> force refresh via rtp2httpd-epg-guard"
/usr/bin/rtp2httpd-epg-guard force
rc=$?
echo "==> health status"
/usr/bin/rtp2httpd-epg-guard status
echo "==> recent log"
tail -n 6 /etc/rtp2httpd/epg-service.log
exit $rc
