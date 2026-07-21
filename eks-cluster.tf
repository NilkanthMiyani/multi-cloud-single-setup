###############################################################################
# AWS / EKS
# Networking for this cluster lives in networking.tf. This file holds the EKS
# cluster, the node group, and the IAM roles they assume. Every resource is
# gated on local.is_aws. All cross-references use [0] indexing.
###############################################################################

# --- Cluster ----------------------------------------------------------------

resource "aws_eks_cluster" "this" {
  count = local.is_aws

  name     = var.cluster_name
  version  = var.k8s_version
  role_arn = aws_iam_role.cluster[0].arn

  vpc_config {
    subnet_ids              = flatten([aws_subnet.public[*].id, aws_subnet.private[*].id])
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = var.public_access_cidrs
    # Left to EKS to auto-manage the cluster security group.
    # security_group_ids      = [aws_security_group.eks_cluster[0].id]
  }

  tags = var.tags

  depends_on = [
    aws_iam_role_policy_attachment.cluster_policy,
  ]
}

resource "aws_iam_role" "cluster" {
  count = local.is_aws

  name = "${var.project}-Cluster-Role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "cluster_policy" {
  count = local.is_aws

  role       = aws_iam_role.cluster[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# --- Cluster security group -------------------------------------------------

resource "aws_security_group" "eks_cluster" {
  count = local.is_aws

  name        = "${var.project}-cluster-sg"
  description = "Cluster communication with worker nodes"
  vpc_id      = aws_vpc.this[0].id

  tags = merge(var.tags, {
    Name = "${var.project}-cluster-sg"
  })
}

resource "aws_security_group_rule" "cluster_inbound" {
  count = local.is_aws

  description              = "Allow worker nodes to communicate with the cluster API Server"
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  security_group_id        = aws_security_group.eks_cluster[0].id
  source_security_group_id = aws_security_group.eks_nodes[0].id
}

resource "aws_security_group_rule" "cluster_outbound" {
  count = local.is_aws

  description              = "Allow cluster API Server to communicate with the worker nodes"
  type                     = "egress"
  from_port                = 1024
  to_port                  = 65535
  protocol                 = "tcp"
  security_group_id        = aws_security_group.eks_cluster[0].id
  source_security_group_id = aws_security_group.eks_nodes[0].id
}

# --- Node group -------------------------------------------------------------

resource "aws_eks_node_group" "this" {
  count = local.is_aws

  cluster_name    = aws_eks_cluster.this[0].name
  node_group_name = var.project
  node_role_arn   = aws_iam_role.node[0].arn
  subnet_ids      = aws_subnet.private[*].id

  scaling_config {
    desired_size = var.node_desired_size
    min_size     = var.node_min_size
    max_size     = var.node_max_size
  }

  ami_type       = var.node_ami_type
  disk_size      = var.node_disk_size
  instance_types = [var.node_size]

  tags = var.tags

  depends_on = [
    aws_iam_role_policy_attachment.node_worker,
    aws_iam_role_policy_attachment.node_cni,
    aws_iam_role_policy_attachment.node_ecr,
  ]
}

# --- IAM: node role ---------------------------------------------------------

resource "aws_iam_role" "node" {
  count = local.is_aws

  name = "${var.project}-Worker-Role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "node_worker" {
  count = local.is_aws

  role       = aws_iam_role.node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "node_cni" {
  count = local.is_aws

  role       = aws_iam_role.node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "node_ecr" {
  count = local.is_aws

  role       = aws_iam_role.node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# --- Node security group ----------------------------------------------------

resource "aws_security_group" "eks_nodes" {
  count = local.is_aws

  name        = "${var.project}-node-sg"
  description = "Security group for all nodes in the cluster"
  vpc_id      = aws_vpc.this[0].id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, {
    Name                                        = "${var.project}-node-sg"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  })
}

resource "aws_security_group_rule" "nodes_internal" {
  count = local.is_aws

  description              = "Allow nodes to communicate with each other"
  type                     = "ingress"
  from_port                = 0
  to_port                  = 65535
  protocol                 = "-1"
  security_group_id        = aws_security_group.eks_nodes[0].id
  source_security_group_id = aws_security_group.eks_nodes[0].id
}

resource "aws_security_group_rule" "nodes_cluster_inbound" {
  count = local.is_aws

  description              = "Allow worker Kubelets and pods to receive communication from the cluster control plane"
  type                     = "ingress"
  from_port                = 1025
  to_port                  = 65535
  protocol                 = "tcp"
  security_group_id        = aws_security_group.eks_nodes[0].id
  source_security_group_id = aws_security_group.eks_cluster[0].id
}
