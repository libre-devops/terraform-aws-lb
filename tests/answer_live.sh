#!/usr/bin/env bash
# Live proof that the load balancers of the three examples are there, that a request from inside the VPC
# gets the answer of the listener it was sent to, and that the log bucket's policy is enough. The
# self-test runs it once the examples are applied, signed in as the identity that applied them. It needs
# terraform, aws, jq and gzip.
#
#   answer_live.sh <the easy example's directory> <the minimal one's> <the complete one's>
#
#   1. every load balancer of the three examples is active and internal, with one security group;
#   2. a function in the complete example's VPC asks each listener at the address in the output urls. The
#      application load balancer answers by itself, with the answer of its Lambda target, with a redirect
#      from port 80 and with one from an old host name. The network load balancer in front of it gives
#      the same answer;
#   3. the Lambda target may be invoked for its own target group and for nothing else;
#   4. the logs are on, Elastic Load Balancing has written its test files to the bucket, and a request
#      from step 2 turns up in an access log.
#
# The easy and the minimal example have no function in their VPC, because one keeps its network
# interfaces for up to 20 minutes after it is deleted. Step 1 is all that is asked of them. The network
# load balancer in front of a cache has no target, so nothing can answer for it.
#
# Step 4 waits for up to 15 minutes: a log file comes every 5 minutes.
#
# Exit: 0 when all of it holds, 1 when something does not. No account id is printed. It leaves nothing
# behind but lines in the function's log and in the load balancer's logs, which go with the example.
set -euo pipefail

easy="$(cd "${1:?Give the directory of the easy example.}" && pwd)"
minimal="$(cd "${2:?Give the directory of the minimal example.}" && pwd)"
complete="$(cd "${3:?Give the directory of the complete example.}" && pwd)"

for tool in aws gzip jq terraform; do
  command -v "$tool" >/dev/null || {
    echo "$tool is not installed." >&2
    exit 1
  }
done

: "${AWS_REGION:?Set AWS_REGION to the Region of the examples.}"
export AWS_PAGER=""

# For how many seconds steps 2 and 4 ask again, and how far apart. A new target of a network load
# balancer can take some minutes to get traffic, and a log file comes every 5 minutes. Step 2 has one
# clock for all it asks, so a run that goes wrong does not keep the load balancers for an hour.
answer_seconds="${PROOF_ANSWER_SECONDS:-900}"
log_seconds="${PROOF_LOG_SECONDS:-900}"
pause="${PROOF_PAUSE:-10}"

failed=0
redact() { sed -E 's/[0-9]{12}/<account id>/g' | tr '\n' ' ' | cut -c1-400; }
proved() { printf 'PROVED: %s\n' "$*"; }
wrong() {
  printf 'WRONG:  %s\n' "$*" >&2
  failed=$((failed + 1))
}

# output <example> <name of the output>: the output as JSON.
output() { terraform -chdir="$1" output -json "$2"; }

# In every request, so that a line of the access log can be told to be from this run.
token="proof-$(date +%s)-$RANDOM"
export PROOF_TOKEN="$token"

# ask <url> <host> <path>: what the listener answered, or the error of the call. aws writes the answer to
# its standard error here, and what it says about the call to /dev/null. tcp:// in the output urls is how
# the load balancer passes the traffic on. What goes through it here is HTTPS.
ask() {
  local event
  event="$(jq -cn --arg url "${1/#tcp:/https:}" --arg host "$2" --arg path "$3?$token" \
    '{url: $url, host: $host, path: $path}')"
  { aws lambda invoke --function-name "$ask_function" --cli-binary-format raw-in-base64-out \
    --payload "$event" /dev/stderr >/dev/null; } 2>&1 || true
}

# expect_answer <what is proved> <jq test of the answer> <url> <host> <path>
expect_answer() {
  local claim="$1" test="$2" answer=""
  shift 2
  while true; do
    answer="$(ask "$@")"
    if jq -e "$test" <<<"$answer" >/dev/null 2>&1; then
      proved "$claim."
      return 0
    fi
    ((SECONDS < answers_by)) || break
    sleep "$pause"
  done
  wrong "$claim: got $(redact <<<"$answer")"
}

# --- 1. The load balancers ----------------------------------------------------------------------------

for example in "$easy" "$minimal" "$complete"; do
  names="$(output "$example" dns_names | jq -r 'keys[]')"
  [[ -n "$names" ]] || wrong "${example##*/} has no load balancer."
  while read -r name; do
    found="$(aws elbv2 describe-load-balancers --names "$name" --output json 2>&1 || true)"
    if jq -e '.LoadBalancers | length == 1 and (.[0] | .State.Code == "active" and .Scheme == "internal"
        and (.SecurityGroups | length == 1))' <<<"$found" >/dev/null 2>&1; then
      proved "$name is active and internal, with one security group."
    else
      wrong "$name is not active and internal with one security group: $(redact <<<"$found")"
    fi
  done <<<"$names"
done

# --- 2. What they answer, asked from inside the VPC ---------------------------------------------------

ask_function="$(output "$complete" ask_function_name | jq -r .)"
urls="$(output "$complete" urls)"

# url <end of the key>: the address of the one listener whose key ends so.
url() { jq -er --arg end "$1" '[to_entries[] | select(.key | test($end)) | .value] | if length == 1 then .[0] else error("not one") end' <<<"$urls"; }
alb_https="$(url '^alb-.*/https$')"
alb_http="$(url '^alb-.*/http-redirect$')"
nlb_https="$(url '^nlb-.*/https$')"
answers_by=$((SECONDS + answer_seconds))

expect_answer "the application load balancer answers /status itself, at a private address, on TLS 1.2 or 1.3" \
  '.status == 200 and .body == "OK" and .private and (.tls | IN("TLSv1.2", "TLSv1.3"))' \
  "$alb_https" app.example.com /status

expect_answer "what no rule matches gets the answer of the Lambda target, with the header that the listener adds" \
  '.status == 200 and .headers["strict-transport-security"] == "max-age=31536000"
    and (.body | fromjson == {message: "Hello from the target", path: "/hello"})' \
  "$alb_https" app.example.com /hello

expect_answer "port 80 answers with a redirect to HTTPS and nothing else" \
  '.status == 301 and .headers.location == "https://app.example.com:443/status?" + env.PROOF_TOKEN and .tls == null' \
  "$alb_http" app.example.com /status

expect_answer "the old host name is sent to the new one" \
  '.status == 301 and .headers.location == "https://app.example.com:443/hello?" + env.PROOF_TOKEN' \
  "$alb_https" www.example.com /hello

expect_answer "/api/ goes to the group of its own, which has no target yet, so the answer is a 503" \
  '.status == 503' \
  "$alb_https" app.example.com /api/hello

expect_answer "the network load balancer gives the answer of the application one behind it" \
  '.status == 200 and .body == "OK" and .private and (.tls | IN("TLSv1.2", "TLSv1.3"))' \
  "$nlb_https" app.example.com /status

# --- 3. Who may invoke the target ---------------------------------------------------------------------

target="$(output "$complete" lambda_target)"
group_arn="$(jq -r .target_group_arn <<<"$target")"
account="$(cut -d: -f5 <<<"$group_arn")"
policy="$(aws lambda get-policy --function-name "$(jq -r .function_name <<<"$target")" --query Policy --output text 2>&1 || true)"
if jq -e --arg group "$group_arn" --arg account "$account" '.Statement | length == 1 and (.[0]
    | .Effect == "Allow" and .Action == "lambda:InvokeFunction"
      and .Principal == {Service: "elasticloadbalancing.amazonaws.com"}
      and .Condition == {StringEquals: {"AWS:SourceAccount": $account}, ArnLike: {"AWS:SourceArn": $group}})' \
  <<<"$policy" >/dev/null 2>&1; then
  proved "the Lambda target may be invoked by Elastic Load Balancing, for its own target group, and by nothing else."
else
  wrong "the policy of the Lambda target is not the one statement it should be: $(redact <<<"$policy")"
fi

# --- 4. The logs --------------------------------------------------------------------------------------

bucket="$(output "$complete" log_bucket | jq -r .)"

# logs_on <end of the load balancer's name> <attribute>...
logs_on() {
  local name arn attributes attribute
  name="$(jq -er --arg end "$1" '[keys[] | select(test($end)) | split("/")[0]] | unique | .[0]' <<<"$urls")"
  shift
  arn="$(aws elbv2 describe-load-balancers --names "$name" --query 'LoadBalancers[0].LoadBalancerArn' --output text)"
  attributes="$(aws elbv2 describe-load-balancer-attributes --load-balancer-arn "$arn" --output json)"
  for attribute in "$@"; do
    if jq -e --arg key "$attribute" --arg bucket "$bucket" '.Attributes | map({(.Key): .Value}) | add
        | .[$key + ".enabled"] == "true" and .[$key + ".bucket"] == $bucket' <<<"$attributes" >/dev/null; then
      proved "$name writes ${attribute%.s3} to the bucket."
    else
      wrong "$name does not write ${attribute%.s3} to the bucket."
    fi
  done
}
logs_on '^alb-.*/https$' access_logs.s3 connection_logs.s3
logs_on '^nlb-.*-cache-' access_logs.s3

# Elastic Load Balancing writes one test file for each log when it is turned on.
for file in access/AWSLogs/"$account"/ELBAccessLogTestFile connection/AWSLogs/"$account"/ELBConnectionLogTestFile; do
  if aws s3api head-object --bucket "$bucket" --key "$file" >/dev/null 2>&1; then
    proved "the bucket has ${file##*/}, so its policy lets Elastic Load Balancing write under ${file%%/*}/."
  else
    wrong "the bucket has no ${file##*/} under ${file%%/*}/."
  fi
done

# in_access_log: whether a log file of the application load balancer has a request of this run.
declare -A seen=()
in_access_log() {
  local key
  while read -r key; do
    [[ "$key" == *.gz && -z "${seen[$key]:-}" ]] || continue
    if aws s3 cp "s3://$bucket/$key" - --only-show-errors 2>/dev/null | gzip -dc | grep -cF "$token" >/dev/null; then
      return 0
    fi
    seen[$key]=1
  done < <(aws s3api list-objects-v2 --bucket "$bucket" --output json \
    --prefix "access/AWSLogs/$account/elasticloadbalancing/" | jq -r '.Contents[]?.Key')
  return 1
}
logged=""
logs_by=$((SECONDS + log_seconds))
while true; do
  if in_access_log; then
    logged=yes
    break
  fi
  ((SECONDS < logs_by)) || break
  sleep "$pause"
done
if [[ -n "$logged" ]]; then
  proved "a request of this run is in an access log in the bucket."
else
  wrong "no access log in the bucket has a request of this run."
fi

if ((failed > 0)); then
  echo "$failed of the claims above do not hold." >&2
  exit 1
fi
echo "All of it holds."
