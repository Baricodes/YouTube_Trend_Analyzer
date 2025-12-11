FROM public.ecr.aws/lambda/python:3.12

WORKDIR /var/task

ENV AWS_REGION=us-east-1

# Copy only this lambda's requirements first (for better layer caching)
COPY src/lambda/ai_idea_generator/requirements.txt /tmp/requirements.txt

# Install dependencies (this layer will be cached if requirements.txt doesn't change)
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Copy only the lambda package __init__.py and this lambda's code
COPY src/lambda/__init__.py /var/task/lambda/__init__.py
COPY src/lambda/ai_idea_generator/ /var/task/lambda/ai_idea_generator/

CMD ["lambda.ai_idea_generator.app.lambda_handler"]

