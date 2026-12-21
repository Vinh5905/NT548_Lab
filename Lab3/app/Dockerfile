FROM python:3.12-slim
WORKDIR /app
COPY Lab3/app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY Lab2/bai3_jenkins/services/ services/
COPY Lab3/app/*.py ./
CMD ["python", "-u", "main.py"]
