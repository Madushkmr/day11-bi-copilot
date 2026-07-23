FROM python:3.11-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

ENV PORT=5011
EXPOSE 5011

CMD ["python", "-m", "src.cli", "serve", "--port", "5011"]
