output "primary_instance_id" { value = aws_instance.primary.id }
output "primary_private_ip" { value = aws_instance.primary.private_ip }
output "replica_instance_id" { value = aws_instance.replica.id }
output "replica_private_ip" { value = aws_instance.replica.private_ip }
output "primary_data_volume_id" { value = aws_ebs_volume.primary.id }
