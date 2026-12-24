# Keep the platform DNS records on their current addresses after the
# other-service records left this root.
moved {
  from = cloudflare_dns_record.additional["links.resend.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.platform["links.resend.chrisvouga.dev_CNAME"]
}
moved {
  from = cloudflare_dns_record.additional["resend.chrisvouga.dev_MX"]
  to   = cloudflare_dns_record.platform["resend.chrisvouga.dev_MX"]
}
moved {
  from = cloudflare_dns_record.additional["send.resend.chrisvouga.dev_MX"]
  to   = cloudflare_dns_record.platform["send.resend.chrisvouga.dev_MX"]
}
moved {
  from = cloudflare_dns_record.additional["resend._domainkey.resend.chrisvouga.dev_TXT"]
  to   = cloudflare_dns_record.platform["resend._domainkey.resend.chrisvouga.dev_TXT"]
}
moved {
  from = cloudflare_dns_record.additional["send.resend.chrisvouga.dev_TXT"]
  to   = cloudflare_dns_record.platform["send.resend.chrisvouga.dev_TXT"]
}
