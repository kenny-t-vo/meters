#!/bin/sh
[ "$*" = "-s read-only -a never app-server --listen stdio://" ] || exit 1

IFS= read -r request || exit 1
case "$request" in
  *'"method":"initialize"'*) ;;
  *) exit 1 ;;
esac
printf '%s\n' '{"method":"ignored"}' '{"id":37,"result":{}}' '{"id":0,"result":{}}'
IFS= read -r request || exit 1
[ "$request" = '{"method":"initialized"}' ] || exit 1

IFS= read -r request || exit 1
case "$request" in
  *'"method":"account/rateLimitResetCredit/consume"'*)
    printf '%s\n' "$request" | /usr/bin/grep -Eq '"idempotencyKey":"[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}"' || exit 1
    if [ -f "$0.keys" ]; then
      printf '%s\n' "$request" | /usr/bin/sed -En 's/.*"idempotencyKey":"([^"]+)".*/\1/p' >> "$0.keys"
    fi
    case "$request" in
      *'"creditId":"reset"'*) outcome=reset ;;
      *'"creditId":"nothingToReset"'*) outcome=nothingToReset ;;
      *'"creditId":"alreadyRedeemed"'*) outcome=alreadyRedeemed ;;
      *'"creditId":'*) exit 1 ;;
      *) outcome=noCredit ;;
    esac
    printf '{"id":1,"result":{"outcome":"%s"}}\n' "$outcome"
    ;;
  *'"method":"account/rateLimits/read"'*)
    printf '%s\n' '{"id":1,"result":{"planType":"pro","primary":{"usedPercent":2,"windowDurationMins":300}}}'
    ;;
  *) exit 1 ;;
esac
