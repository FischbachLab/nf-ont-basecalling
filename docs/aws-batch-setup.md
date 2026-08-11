# AWS Batch Setup Guide

This document describes the AWS infrastructure required to run the ONT FAST5
basecalling pipeline on AWS Batch with GPU and CPU profiles.

## 1. S3 Buckets

Create three S3 buckets (or use existing ones):

| Bucket | Purpose | Example |
|--------|---------|---------|
| Input bucket | FAST5 raw data | `my-ont-input` |
| Output bucket | Pipeline results (BAM, FASTQ, QC) | `my-ont-output` |
| Work bucket | Nextflow intermediate/scratch files | `my-ont-work` |

```bash
aws s3api create-bucket --bucket my-ont-input  --region us-east-1
aws s3api create-bucket --bucket my-ont-output --region us-east-1
aws s3api create-bucket --bucket my-ont-work  --region us-east-1
```

Upload your FAST5 data:
```bash
aws s3 sync /local/fast5/ s3://my-ont-input/run001/fast5/
```

## 2. Container Images (ECR)

Build and push the three container images to Amazon ECR.

```bash
# Create ECR repositories
aws ecr create-repository --repository-name ont/dorado-gpu
aws ecr create-repository --repository-name ont/dorado-cpu
aws ecr create-repository --repository-name ont/ont-tools

# Authenticate Docker to ECR
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account>.dkr.ecr.us-east-1.amazonaws.com

# Build and push (from the containers/ directory)
cd containers/

docker build -f Dockerfile.dorado-gpu -t ont/dorado-gpu .
docker tag ont/dorado-gpu:latest <account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-gpu:latest
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-gpu:latest

docker build -f Dockerfile.dorado-cpu -t ont/dorado-cpu .
docker tag ont/dorado-cpu:latest <account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-cpu:latest
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-cpu:latest

docker build -f Dockerfile.ont-tools -t ont/ont-tools .
docker tag ont/ont-tools:latest <account>.dkr.ecr.us-east-1.amazonaws.com/ont/ont-tools:latest
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/ont/ont-tools:latest
```

Update `nextflow.config` with your ECR URIs:
```groovy
params {
    container_dorado_gpu = '<account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-gpu:latest'
    container_dorado_cpu = '<account>.dkr.ecr.us-east-1.amazonaws.com/ont/dorado-cpu:latest'
    container_ont_tools  = '<account>.dkr.ecr.us-east-1.amazonaws.com/ont/ont-tools:latest'
}
```

## 3. GPU AMI

AWS Batch GPU jobs require an AMI with NVIDIA drivers and CUDA. Use one of:

**Option A: AWS-optimized GPU AMI (recommended)**
- AMI: `amzn2-ami-ecs-gpu-hvm-2.0.x-x86_64-ebs` (Amazon ECS-optimized Amazon Linux 2 GPU AMI)
- These AMIs come with NVIDIA drivers and Docker + NVIDIA Container Toolkit pre-installed.
- Find the latest: `aws ssm get-parameters --names /aws/service/ecs/optimized-ami/2/amazon-linux-2/gpu/recommended`

**Option B: Custom AMI**
- Start from `Amazon Linux 2` or `Ubuntu 22.04`
- Install NVIDIA drivers + CUDA 12.x
- Install NVIDIA Container Toolkit (`nvidia-docker2`)
- Install ECS agent
- Create the AMI and reference it in your compute environment launch template

## 4. IAM Roles

### Task Execution Role (`ecsTaskExecutionRole`)
```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "ecr:GetAuthorizationToken",
                "ecr:BatchCheckLayerAvailability",
                "ecr:GetDownloadUrlForLayer",
                "ecr:BatchGetImage"
            ],
            "Resource": "*"
        },
        {
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:PutObject",
                "s3:ListBucket"
            ],
            "Resource": [
                "arn:aws:s3:::my-ont-input",
                "arn:aws:s3:::my-ont-input/*",
                "arn:aws:s3:::my-ont-output",
                "arn:aws:s3:::my-ont-output/*",
                "arn:aws:s3:::my-ont-work",
                "arn:aws:s3:::my-ont-work/*"
            ]
        },
        {
            "Effect": "Allow",
            "Action": ["logs:CreateLogStream", "logs:PutLogEvents"],
            "Resource": "*"
        }
    ]
}
```

### Nextflow execution role (for the machine launching Nextflow)
Needs `batch:SubmitJob`, `batch:DescribeJobs`, `batch:TerminateJob`,
`batch:RegisterJobDefinition`, `batch:ListJobs`, plus S3 and ECR access.

## 5. Batch Compute Environments & Queues

### GPU Compute Environment
```bash
aws batch create-compute-environment \
    --compute-environment-name gpu-env \
    --type MANAGED \
    --state ENABLED \
    --compute-resources \
        type=EC2,minvCpus=0,maxvCpus=256,desiredvCpus=0,\
instanceTypes=["p3.2xlarge","g4dn.xlarge"],\
imageId=<gpu-ami-id>,\
subnets=["subnet-xxx"],securityGroupIds=["sg-xxx"],\
instanceRole=arn:aws:iam::<account>:instance-profile/ecsInstanceRole
```

### CPU Compute Environment
```bash
aws batch create-compute-environment \
    --compute-environment-name cpu-env \
    --type MANAGED \
    --state ENABLED \
    --compute-resources \
        type=EC2,minvCpus=0,maxvCpus=256,desiredvCpus=0,\
instanceTypes=["c5.4xlarge","m5.4xlarge"],\
subnets=["subnet-xxx"],securityGroupIds=["sg-xxx"],\
instanceRole=arn:aws:iam::<account>:instance-profile/ecsInstanceRole
```

### Job Queues
```bash
aws batch create-job-queue \
    --job-queue-name gpu-queue \
    --state ENABLED \
    --priority 100 \
    --compute-environment-order order=1,computeEnvironment=gpu-env

aws batch create-job-queue \
    --job-queue-name cpu-queue \
    --state ENABLED \
    --priority 100 \
    --compute-environment-order order=1,computeEnvironment=cpu-env
```

## 6. Nextflow AWS Configuration

Create or edit `~/.nextflow/config` (or a site-specific config):

```groovy
aws {
    region = 'us-east-1'
    // Option A: use IAM instance role (recommended if running on EC2)
    // Option B: explicit credentials
    // accessKey = 'AKIA...'
    // secretKey = '...'
    batch {
        cliPath = '/usr/local/bin/aws'
        maxTransferAttempts = 3
    }
}
```

Uncomment the `queue` settings in `nextflow.config` profiles and set them
to your queue names:
```groovy
profiles {
    gpu {
        process {
            withLabel: 'gpu' {
                queue = 'gpu-queue'
            }
            withLabel: 'cpu' {
                queue = 'cpu-queue'
            }
        }
    }
}
```

## 7. Running the Pipeline

```bash
# GPU profile (HAC model, recommended)
nextflow run main.nf \
    --fast5_dir s3://my-ont-input/run001/fast5/ \
    --outdir s3://my-ont-output/run001/ \
    -profile gpu \
    -work-dir s3://my-ont-work/run001/

# CPU profile (use fast model for usable speed)
nextflow run main.nf \
    --fast5_dir s3://my-ont-input/run001/fast5/ \
    --outdir s3://my-ont-output/run001/ \
    --model dna_r10.4.1_e8.2_400bps_fast \
    -profile cpu \
    -work-dir s3://my-ont-work/run001/

# With modified bases (5mC + 5hmC)
nextflow run main.nf \
    --fast5_dir s3://my-ont-input/run001/fast5/ \
    --outdir s3://my-ont-output/run001/ \
    --modified_bases 5mCG_5hmCG \
    -profile gpu \
    -work-dir s3://my-ont-work/run001/
```

## 8. Cost Estimates (approximate)

| Instance | Hourly cost | Use | Throughput |
|----------|-------------|-----|------------|
| p3.2xlarge (V100) | ~$3.06/h | HAC basecall | ~2-3M reads/h |
| g4dn.xlarge (T4) | ~$0.526/h | HAC basecall | ~1-2M reads/h |
| c5.4xlarge | ~$0.68/h | FAST5→POD5, demux, QC | - |

For a 50M read run on GPU (g4dn): ~25-50h → ~$13-26 basecalling cost.
For FAST5→POD5 conversion (50M reads): ~2h on c5.4xlarge → ~$1.4.
