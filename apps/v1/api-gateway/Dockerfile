FROM nginx:1.27-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
# auto = 16 workers estourando o quota de 0.5 vCPU (92% dos periodos throttled).
RUN sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf
EXPOSE 8000