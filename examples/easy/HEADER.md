<!--
  Header for the easy example README. Edit this file, then run `just docs`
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

# Easy example

**Billed by the hour while it exists**: one load balancer, at $0.02646 an hour in
[Europe (London)](https://aws.amazon.com/elasticloadbalancing/pricing/). Destroy it when you have finished with
it.

Tags, a VPC, a security group and one call with one listener, which answers HTTPS with a fixed response. The
module makes the load balancer internal, takes TLS 1.2 and 1.3 only and adds the redirect from port 80.

| What | Value |
|------|-------|
| VPC | One, with two private subnets and no way out. |
| Security group | 443 and 80 in, from the range of the VPC. Nothing out. |
| Certificate | Self-signed, so that the example needs no domain and nothing public. With a domain, `certificate_arn` comes from [`libre-devops/acm-certificate/aws`](https://github.com/libre-devops/terraform-aws-acm-certificate). |

The output `urls` has the address, which answers inside the VPC only. From a machine in it:

```sh
curl --insecure "<the address>"
```

```text
Hello from the load balancer
```

`--insecure` is for the self-signed certificate. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e easy`, which applies the stack then always
destroys it.

The plan warns that the load balancer has no access logs and no deletion protection, that the VPC has no
flow log, and that AWS does not renew an imported certificate. A test stack can do without all four.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
