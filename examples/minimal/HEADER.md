<!--
  Header for the minimal example README. Edit this file, then run `just docs`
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

# Minimal example

**Billed by the hour while it exists**: one load balancer. Destroy it when you have finished with it.

The smallest useful call to this module: one internal application load balancer that answers HTTPS with a
fixed response, and the redirect from port 80 that the module adds. The certificate is self-signed, so the
example needs no domain, and nothing outside the VPC can reach it. The environment comes from the Terraform
workspace (`terraform.workspace`), not a variable. Run it with `just e2e minimal`, which applies the stack
then always destroys it.

The plan warns that the load balancer has no access logs and no deletion protection, that the VPC has no
flow log, and that AWS does not renew an imported certificate. A test stack can do without all four.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
