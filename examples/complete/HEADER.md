<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

**Billed by the hour while it exists**: three load balancers, at $0.02646 an hour each in
[Europe (London)](https://aws.amazon.com/elasticloadbalancing/pricing/). Destroy it when you have finished with
it.

Three internal load balancers in the two private subnets of one VPC that has no way out:

| Load balancer | What it does |
|---------------|--------------|
| `alb-...-001`, application | Answers HTTPS and sends what it gets to a Lambda function. One rule answers `/status` itself, one sends an old host name to the new one, and one sends `/api/*` to a second target group with a health check of its own. |
| `nlb-...-001`, network | Passes TCP on port 443 to the first one. It is a second call of the module, because its target is an output of the first. |
| `nlb-...-cache-001`, network | Takes TLS off on port 6379 in front of a cache. |

The target groups of the API and the cache are empty, as they are before an Auto Scaling group or an Amazon ECS
service fills them. So `/api/*` answers with a 503, and nothing answers on port 6379.

**Logs** go to one bucket: the access and the connection logs of the application load balancer, and the access
logs of the one that takes TLS off. The bucket's policy is an output of the module. The network load balancer
on port 443 has none, because [AWS logs TLS listeners only](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html),
and its requests are in the logs of the application one.

**To ask from inside the VPC** there is a second function, which may reach the two load balancers on port 443, and
the first on port 80, and nothing else. It is called through the Lambda API, so this works from anywhere that
you are signed in to the account:

```sh
aws lambda invoke --function-name "$(terraform output -raw ask_function_name)" \
  --cli-binary-format raw-in-base64-out \
  --payload '{"url": "<the https address in the output urls>", "host": "app.example.com", "path": "/status"}' \
  /dev/stdout
```

**The destroy can take 20 minutes or more.** A function in a VPC
[keeps its network interfaces for up to 20 minutes](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc.html)
after it is deleted, and its security group and the subnets wait for them. The load balancers go first, so they
are not billed for that time.

The certificate is self-signed, so the example needs no domain. The environment comes from the Terraform
workspace (`terraform.workspace`), not a variable. Run it with `just e2e complete`, which applies the stack
then always destroys it.

The plan warns about deletion protection, about the log bucket, which a destroy empties, about the VPC, which
has no flow log, and about the imported certificate, which AWS does not renew. A test stack can do without them.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
