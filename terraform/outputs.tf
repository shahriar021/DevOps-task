output "instance_id" {
  value = aws_instance.app.id
}
output "url" {
  value = "http://${aws_instance.app.public_ip}:8080"
}
