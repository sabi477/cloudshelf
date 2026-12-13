# Bugün teslim için adım adım rehber (yaklaşık 3–4 saat)

> Bu dosya ekip içi kullanım için. İstersen teslimden önce repodan silebilirsin.

## 0. Hazırlık (15 dk)
- [ ] Azure CLI, AWS CLI, Terraform ≥ 1.10 ve git kurulu mu kontrol et: `az version`, `aws --version`, `terraform version`
- [ ] **Bütçe alarmlarını oluştur (önce bunu yap):**
  - Azure Portal → Cost Management → Budgets → + Add → 5 USD, %80 ve %100'de e-posta
  - AWS Console → Billing → Budgets → Create budget → "Zero spend" veya 5 USD aylık
  - İkisinin de ekran görüntüsünü al
- [ ] GA4: analytics.google.com → Admin → Create property → Web data stream → **Measurement ID (G-…)** kopyala
- [ ] Entra ID kontrolü: Azure Portal → Microsoft Entra ID → App registrations → "New registration" butonu aktif mi? Değilse kişisel Microsoft hesabıyla açılmış bir Azure aboneliği/tenant kullanın.
- [ ] AWS hesabı **normal free-tier hesabı** olmalı (AWS Academy Learner Lab OIDC rolü oluşturamaz).

## 1. GitHub reposu (10 dk)
```bash
cd cloudshelf
git init -b main && git add . && git commit -m "CloudShelf: initial commit"
gh repo create <kullanici>/cloudshelf --public --source . --push   # veya web'den oluşturup push et
```

## 2. Bootstrap (20 dk)
```bash
az login
GITHUB_REPO=<kullanici>/cloudshelf LOCATION=westeurope ./bootstrap/azure-bootstrap.sh
aws configure
GITHUB_REPO=<kullanici>/cloudshelf AWS_REGION=eu-central-1 ./bootstrap/aws-bootstrap.sh
```
Windows kullanıyorsan bu betikleri **Git Bash** veya **WSL** içinde çalıştır (ya da Azure Cloud Shell'de).

Çıkan değerleri GitHub → Settings → Secrets and variables → Actions → **Variables** sekmesine ekle:
`AZURE_CLIENT_ID, AZURE_TENANT_ID, AZURE_SUBSCRIPTION_ID, TFSTATE_RG, TFSTATE_SA, AWS_ROLE_ARN, AWS_REGION, TFSTATE_BUCKET, GA_MEASUREMENT_ID`

## 3. İlk deploy (15 dk)
GitHub → Actions → **Deploy – terraform apply and release** → Run workflow.
Bittiğinde özet sayfasında Front end URL'si görünür. (Bu noktada giriş henüz çalışmaz, normal.)

## 4. Entra app registration (10 dk, kendi bilgisayarından)
```bash
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
cd infra/entra
terraform init -backend-config="resource_group_name=<TFSTATE_RG>" -backend-config="storage_account_name=<TFSTATE_SA>"
terraform apply -var="tfstate_resource_group=<TFSTATE_RG>" -var="tfstate_storage_account=<TFSTATE_SA>"
```
Sonra **Deploy** workflow'unu tekrar çalıştır. Artık siteye girip "Sign in with Microsoft" ile giriş yapabilirsin.

## 5. PR akışı (video için, 10 dk)
```bash
git checkout -b feature/footer
# frontend/index.html içinde footer metnini değiştir
git commit -am "Update footer" && git push -u origin feature/footer
gh pr create --fill
```
PR'da "PR – checks and terraform plan" çalışır → plan çıktısı job summary'de. Merge et → Deploy çalışır.

## 6. Video çekimi (10 dk'yı geçme)
1. **1 dk:** Fikir + README'deki mimari diyagram.
2. **4 dk:** Siteyi aç → Entra ile giriş → dosya yükle (status `pending` → `processed`) → AWS Console'da DynamoDB öğesi, S3'te `uploads/` ve `processed/…json`, Lambda CloudWatch logu → GA4 **Realtime** ekranında `upload_file` olayı.
3. **4 dk:** `infra/` Terraform kodu (iki stack, remote state), PR'daki plan, merge sonrası deploy, Azure Key Vault → Secrets (değerleri **gösterme**, sadece isimleri), Function App → Environment variables'da `@Microsoft.KeyVault(...)` referansları.
4. **1 dk:** Maliyet ekranları (Azure Cost analysis + AWS Billing) ve iyileştirmeler.

Videoyu YouTube'a **liste dışı** yükle, linki README'ye koy.

## 7. README'yi tamamla ve teslim et
- [ ] Ekip isimleri + katkılar, video linki, canlı URL
- [ ] `docs/cost-azure.png` ve `docs/cost-aws.png` maliyet ekran görüntüleri
- [ ] Repo linkini teslim et
- [ ] Videodan sonra: Actions → **Destroy** (`destroy` yaz) + `infra/entra` içinde `terraform destroy`

## Bir şey bozulursa
README'deki "Troubleshooting" bölümüne bak. En olası iki sorun:
- Function App oluşturulamıyor → `infra/azure/variables.tf` içinde `use_kv_for_host_storage` varsayılanını `false` yap.
- Bölge/kota hatası → `location` değerini `northeurope` veya `swedencentral` yap.
- PR'da `terraform fmt` hatası → `terraform fmt -recursive infra` çalıştır, commit et.
