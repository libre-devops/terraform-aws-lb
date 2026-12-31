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

**Billed by the hour while it exists**: two load balancers. Destroy it when you have finished with it.

An application load balancer and a network load balancer in one VPC, both internal:

- The first answers HTTPS and forwards to an application. One rule answers `/status` itself, one sends an old
  host name to the new one, and one sends `/api/*` to a second target group with a health check of its own.
- The second passes TCP on port 5432 to a database.

The three target groups are empty, as they are before an Auto Scaling group or an Amazon ECS service fills
them, so a forward answers with a 503. The certificate is self-signed, so the example needs no domain. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

**To make the first one public**, change one line in `main.tf`: `internal = true` to `internal = false`. It
then needs public subnets as well, and a security group that takes 80 and 443 from the internet.

**Access logs are off**, because the bucket needs a policy that lets AWS write to it. For an application load
balancer that is `s3:PutObject` for `logdelivery.elasticloadbalancing.amazonaws.com` on
`<bucket>/<prefix>/AWSLogs/<account id>/*`, on a bucket encrypted with Amazon S3 managed keys:
[access logs of an Application Load Balancer](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html).
A network load balancer needs
[another policy](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-access-logs.html).

The plan warns about the logs, about deletion protection, about the TCP listener, about the VPC, which has no
flow log, and about the imported certificate, which AWS does not renew. A test stack can do without them.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
